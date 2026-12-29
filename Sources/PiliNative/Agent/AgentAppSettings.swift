import Foundation

struct AgentSettingsChangeReceipt: Sendable {
  let id: UUID
  let applied: [AgentSettingChangeItem]
  let failures: [String]
}

/// Complete, validated registry of app settings controllable by the AI Agent,
/// with live UserDefaults synchronization, side-effect triggers, and atomic Undo.
@MainActor final class AgentAppSettings {
  static let shared = AgentAppSettings()

  struct Descriptor {
    let key: String
    let title: String
    let category: String
    let storageKey: String
    let kindHint: String
    let keywords: String
    let read: @MainActor () -> String
    let write: @MainActor (AgentJSONValue) throws -> String
    let reset: @MainActor () -> String
  }

  private struct BackupSnapshot {
    let entries: [(storageKey: String, hadValue: Bool, rawValue: Any?)]
    let touchedHighRefresh: Bool
  }

  private lazy var descriptors: [Descriptor] = buildAllDescriptors()
  private lazy var byKey: [String: Descriptor] = Dictionary(uniqueKeysWithValues: descriptors.map { ($0.key, $0) })
  private var undoStore: [UUID: BackupSnapshot] = [:]
  private var undoOrder: [UUID] = []

  private init() {}

  var categories: [String] {
    var seen = Set<String>()
    return descriptors.compactMap { seen.insert($0.category).inserted ? $0.category : nil }
  }

  // MARK: - Search & Inspection

  func list(category: String?, query: String?, limit: Int = 50) -> String {
    let catTrim = category?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let qTrim = query?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
    let tokens = qTrim.split(whereSeparator: { $0.isWhitespace || $0 == "、" || $0 == "," || $0 == "，" }).map(String.init)

    var matches = descriptors.filter { d in
      if !catTrim.isEmpty && !d.category.localizedStandardContains(catTrim) && catTrim != "全部" && catTrim.lowercased() != "all" {
        return false
      }
      guard !tokens.isEmpty else { return true }
      let haystack = "\(d.key) \(d.title) \(d.category) \(d.kindHint) \(d.keywords)".lowercased()
      return tokens.allSatisfy { haystack.contains($0) }
        || tokens.contains { haystack.contains($0) }
    }

    if !tokens.isEmpty {
      matches.sort { a, b in
        let ha = "\(a.key) \(a.title) \(a.keywords)".lowercased()
        let hb = "\(b.key) \(b.title) \(b.keywords)".lowercased()
        let sa = tokens.reduce(0) { $0 + (ha.contains($1) ? 1 : 0) }
        let sb = tokens.reduce(0) { $0 + (hb.contains($1) ? 1 : 0) }
        return sa > sb
      }
    }

    if matches.isEmpty {
      return "未找到匹配的设置项。可用分类：\(categories.joined(separator: "、"))。可改用更简短的关键词或留空查看某个分类。"
    }

    let capped = Array(matches.prefix(max(1, min(limit, 80))))
    var lines: [String] = ["共找到 \(matches.count) 项设置（展示前 \(capped.count) 项）："]
    var lastCategory = ""
    for d in capped {
      if d.category != lastCategory {
        lastCategory = d.category
        lines.append("\n【\(lastCategory)】")
      }
      lines.append("- \(d.key) | \(d.title) | 当前: \(d.read()) | 允许值: \(d.kindHint)")
    }
    if matches.count > capped.count {
      lines.append("\n（还有 \(matches.count - capped.count) 项，可通过 category 或 query 进一步筛选）")
    }
    return lines.joined(separator: "\n")
  }

  // MARK: - Batch Apply & Undo

  func applyBatch(_ rawChanges: [(key: String, value: AgentJSONValue)]) -> AgentSettingsChangeReceipt {
    let defaults = UserDefaults.standard
    var savedStorageKeys = Set<String>()
    var backupEntries: [(storageKey: String, hadValue: Bool, rawValue: Any?)] = []
    var touchedHighRefresh = false
    var applied: [AgentSettingChangeItem] = []
    var failures: [String] = []

    for (rawKey, val) in rawChanges {
      let key = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
      guard let d = resolveDescriptor(key) else {
        failures.append("未知设置项「\(key)」，请先用 list_app_settings 查询准确 key")
        continue
      }
      if savedStorageKeys.insert(d.storageKey).inserted {
        let obj = defaults.object(forKey: d.storageKey)
        backupEntries.append((d.storageKey, obj != nil, obj))
      }
      if d.storageKey == HighRefreshRate.key {
        touchedHighRefresh = true
      }
      let before = d.read()
      do {
        let after = try d.write(val)
        applied.append(AgentSettingChangeItem(key: d.key, title: d.title, oldValue: before, newValue: after))
      } catch {
        failures.append("\(d.title)(\(d.key)): \(error.localizedDescription)")
      }
    }

    let receiptID = UUID()
    if !applied.isEmpty {
      recordBackup(id: receiptID, snapshot: BackupSnapshot(entries: backupEntries, touchedHighRefresh: touchedHighRefresh))
    }
    return AgentSettingsChangeReceipt(id: receiptID, applied: applied, failures: failures)
  }

  func resetKeys(_ rawKeys: [String]) -> AgentSettingsChangeReceipt {
    let defaults = UserDefaults.standard
    var savedStorageKeys = Set<String>()
    var backupEntries: [(storageKey: String, hadValue: Bool, rawValue: Any?)] = []
    var touchedHighRefresh = false
    var applied: [AgentSettingChangeItem] = []
    var failures: [String] = []

    for rawKey in rawKeys {
      let key = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
      guard let d = resolveDescriptor(key) else {
        failures.append("未知设置项「\(key)」")
        continue
      }
      if savedStorageKeys.insert(d.storageKey).inserted {
        let obj = defaults.object(forKey: d.storageKey)
        backupEntries.append((d.storageKey, obj != nil, obj))
      }
      if d.storageKey == HighRefreshRate.key {
        touchedHighRefresh = true
      }
      let before = d.read()
      let after = d.reset()
      applied.append(AgentSettingChangeItem(key: d.key, title: d.title, oldValue: before, newValue: after))
    }

    let receiptID = UUID()
    if !applied.isEmpty {
      recordBackup(id: receiptID, snapshot: BackupSnapshot(entries: backupEntries, touchedHighRefresh: touchedHighRefresh))
    }
    return AgentSettingsChangeReceipt(id: receiptID, applied: applied, failures: failures)
  }

  @discardableResult
  func undo(receiptID: UUID) -> Bool {
    guard let snapshot = undoStore.removeValue(forKey: receiptID) else { return false }
    undoOrder.removeAll { $0 == receiptID }
    let defaults = UserDefaults.standard
    for entry in snapshot.entries {
      if entry.hadValue, let val = entry.rawValue {
        defaults.set(val, forKey: entry.storageKey)
      } else {
        defaults.removeObject(forKey: entry.storageKey)
      }
    }
    if snapshot.touchedHighRefresh {
      HighRefreshRate.shared.set(defaults.bool(forKey: HighRefreshRate.key))
    }
    return true
  }

  private func recordBackup(id: UUID, snapshot: BackupSnapshot) {
    undoStore[id] = snapshot
    undoOrder.append(id)
    while undoOrder.count > 24 {
      let oldest = undoOrder.removeFirst()
      undoStore.removeValue(forKey: oldest)
    }
  }

  private func resolveDescriptor(_ raw: String) -> Descriptor? {
    if let exact = byKey[raw] { return exact }
    let lower = raw.lowercased()
    if let ci = descriptors.first(where: { $0.key.lowercased() == lower }) { return ci }
    if let byTitle = descriptors.first(where: { $0.title == raw }) { return byTitle }
    return nil
  }

  // MARK: - Typed Helpers

  private func parseBool(_ v: AgentJSONValue) throws -> Bool {
    if let b = v.boolValue { return b }
    if let s = v.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
      if ["开", "开启", "打开", "是", "启用", "on", "yes", "enable", "enabled"].contains(s) { return true }
      if ["关", "关闭", "否", "停用", "禁用", "off", "no", "disable", "disabled"].contains(s) { return false }
    }
    throw ServiceError("需要布尔值 true/false")
  }

  private func boolLabel(_ b: Bool) -> String { b ? "开启" : "关闭" }

  private func boolSetting(
    key: String, title: String, category: String, defaultValue: Bool,
    keywords: String = "", onWrite: (@MainActor (Bool) -> Void)? = nil
  ) -> Descriptor {
    Descriptor(
      key: key, title: title, category: category, storageKey: key,
      kindHint: "bool (true=开启, false=关闭)", keywords: keywords,
      read: {
        let d = UserDefaults.standard
        let current = d.object(forKey: key) as? Bool ?? defaultValue
        return current ? "开启" : "关闭"
      },
      write: { val in
        let b = try self.parseBool(val)
        UserDefaults.standard.set(b, forKey: key)
        onWrite?(b)
        return b ? "开启" : "关闭"
      },
      reset: {
        UserDefaults.standard.set(defaultValue, forKey: key)
        onWrite?(defaultValue)
        return defaultValue ? "开启" : "关闭"
      }
    )
  }

  private func doubleSetting(
    key: String, title: String, category: String, defaultValue: Double,
    range: ClosedRange<Double>, unit: String = "", keywords: String = ""
  ) -> Descriptor {
    let hint = "number (\(range.lowerBound.formatted())...\(range.upperBound.formatted())\(unit.isEmpty ? "" : " " + unit))"
    func fmt(_ x: Double) -> String {
      let s = x.rounded() == x ? String(Int(x)) : String(format: "%.2g", x)
      return unit.isEmpty ? s : "\(s)\(unit)"
    }
    return Descriptor(
      key: key, title: title, category: category, storageKey: key,
      kindHint: hint, keywords: keywords,
      read: {
        let v = (UserDefaults.standard.object(forKey: key) as? NSNumber)?.doubleValue ?? defaultValue
        return fmt(v)
      },
      write: { val in
        guard let n = val.doubleValue, n.isFinite, range.contains(n) else {
          throw ServiceError("数值需在 \(range.lowerBound)...\(range.upperBound) 范围内")
        }
        UserDefaults.standard.set(n, forKey: key)
        return fmt(n)
      },
      reset: {
        UserDefaults.standard.set(defaultValue, forKey: key)
        return fmt(defaultValue)
      }
    )
  }

  private func intSetting(
    key: String, title: String, category: String, defaultValue: Int,
    range: ClosedRange<Int>, unit: String = "", keywords: String = ""
  ) -> Descriptor {
    let hint = "integer (\(range.lowerBound)...\(range.upperBound)\(unit.isEmpty ? "" : " " + unit))"
    func fmt(_ x: Int) -> String { unit.isEmpty ? "\(x)" : "\(x)\(unit)" }
    return Descriptor(
      key: key, title: title, category: category, storageKey: key,
      kindHint: hint, keywords: keywords,
      read: {
        let v = (UserDefaults.standard.object(forKey: key) as? NSNumber)?.intValue ?? defaultValue
        return fmt(v)
      },
      write: { val in
        guard let n = val.intValue, range.contains(n) else {
          throw ServiceError("整数需在 \(range.lowerBound)...\(range.upperBound) 范围内")
        }
        UserDefaults.standard.set(n, forKey: key)
        return fmt(n)
      },
      reset: {
        UserDefaults.standard.set(defaultValue, forKey: key)
        return fmt(defaultValue)
      }
    )
  }

  private func enumStringSetting(
    key: String, title: String, category: String, defaultValue: String,
    options: [(value: String, label: String)], keywords: String = ""
  ) -> Descriptor {
    let hint = "string: " + options.map { "\($0.value)(\($0.label))" }.joined(separator: " | ")
    func labelFor(_ raw: String) -> String {
      options.first(where: { $0.value == raw })?.label ?? raw
    }
    return Descriptor(
      key: key, title: title, category: category, storageKey: key,
      kindHint: hint, keywords: keywords + " " + options.map(\.label).joined(separator: " "),
      read: {
        let raw = UserDefaults.standard.string(forKey: key) ?? defaultValue
        return labelFor(raw)
      },
      write: { val in
        guard let s = val.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else {
          throw ServiceError("请选择有效值：\(hint)")
        }
        let lower = s.lowercased()
        guard let hit = options.first(where: { $0.value.lowercased() == lower || $0.label.lowercased() == lower }) else {
          throw ServiceError("无效选项「\(s)」，可选：\(hint)")
        }
        UserDefaults.standard.set(hit.value, forKey: key)
        return hit.label
      },
      reset: {
        UserDefaults.standard.set(defaultValue, forKey: key)
        return labelFor(defaultValue)
      }
    )
  }

  private func enumIntSetting(
    key: String, title: String, category: String, defaultValue: Int,
    options: [(value: Int, label: String)], keywords: String = ""
  ) -> Descriptor {
    let hint = "int/string: " + options.map { "\($0.value)(\($0.label))" }.joined(separator: " | ")
    func labelFor(_ raw: Int) -> String {
      options.first(where: { $0.value == raw })?.label ?? "\(raw)"
    }
    return Descriptor(
      key: key, title: title, category: category, storageKey: key,
      kindHint: hint, keywords: keywords + " " + options.map(\.label).joined(separator: " "),
      read: {
        let raw = (UserDefaults.standard.object(forKey: key) as? NSNumber)?.intValue ?? defaultValue
        return labelFor(raw)
      },
      write: { val in
        if let n = val.intValue, let hit = options.first(where: { $0.value == n }) {
          UserDefaults.standard.set(hit.value, forKey: key)
          return hit.label
        }
        if let s = val.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           let hit = options.first(where: { $0.label.lowercased() == s || $0.label.lowercased().contains(s) }) {
          UserDefaults.standard.set(hit.value, forKey: key)
          return hit.label
        }
        throw ServiceError("无效选项，可选：\(hint)")
      },
      reset: {
        UserDefaults.standard.set(defaultValue, forKey: key)
        return labelFor(defaultValue)
      }
    )
  }

  private func stringSetting(
    key: String, title: String, category: String, defaultValue: String = "",
    hint: String = "string", keywords: String = ""
  ) -> Descriptor {
    Descriptor(
      key: key, title: title, category: category, storageKey: key,
      kindHint: hint, keywords: keywords,
      read: {
        let s = UserDefaults.standard.string(forKey: key) ?? defaultValue
        return s.isEmpty ? "（空）" : s
      },
      write: { val in
        let s = val.stringValue ?? ""
        UserDefaults.standard.set(s, forKey: key)
        return s.isEmpty ? "（已清空）" : s
      },
      reset: {
        UserDefaults.standard.set(defaultValue, forKey: key)
        return defaultValue.isEmpty ? "（空）" : defaultValue
      }
    )
  }

  // MARK: - Build Registry

  private func buildAllDescriptors() -> [Descriptor] {
    var list: [Descriptor] = []
    list += appearanceDescriptors()
    list += navigationDescriptors()
    list += playbackDescriptors()
    list += detailAndGestureDescriptors()
    list += sponsorDescriptors()
    list += danmakuDescriptors()
    list += contentFilterDescriptors()
    list += replyAndDynamicDescriptors()
    list += searchAndNoticeDescriptors()
    list += systemDescriptors()
    return list
  }

  private func appearanceDescriptors() -> [Descriptor] {
    let cat = "外观与主题"
    let colorOptions: [(Int, String)] = ThemeSeeds.colors.enumerated().map { ($0.offset, $0.element.name) }
    let paletteOptions: [(Int, String)] = ThemeSeeds.styles.enumerated().map { ($0.offset, $0.element) }
    var r: [Descriptor] = []
    r.append(enumStringSetting(
      key: "appearance", title: "外观模式", category: cat, defaultValue: "system",
      options: [("system", "跟随系统"), ("light", "浅色"), ("dark", "深色")],
      keywords: "深色 暗黑 夜间 浅色 亮色 theme dark light mode"
    ))
    r.append(boolSetting(key: "appearance.pureBlack", title: "深色模式纯黑背景", category: cat, defaultValue: false, keywords: "纯黑 OLED amoled pure black"))
    r.append(boolSetting(key: ThemeSeeds.systemKey, title: "跟随系统强调色", category: cat, defaultValue: false, keywords: "系统 主题色 强调色 accent"))
    r.append(enumIntSetting(
      key: ThemeSeeds.seedKey, title: "主题颜色", category: cat, defaultValue: 0,
      options: colorOptions, keywords: "主题 颜色 配色 粉 蓝 绿 紫 橙 红 color theme"
    ))
    r.append(enumIntSetting(
      key: ThemeSeeds.styleKey, title: "配色风格", category: cat, defaultValue: 10,
      options: paletteOptions, keywords: "配色 风格 色调 palette"
    ))
    r.append(Descriptor(
      key: "images.nightDim", title: "深色模式调暗网络图片", category: cat, storageKey: "images.nightTint",
      kindHint: "bool (true=开启调暗, false=不调暗)", keywords: "护眼 夜间 图片 调暗 night dim",
      read: {
        let raw = (UserDefaults.standard.object(forKey: "images.nightTint") as? NSNumber)?.intValue ?? NightAppearance.white
        return raw != NightAppearance.white ? "开启" : "关闭"
      },
      write: { val in
        let on = try self.parseBool(val)
        UserDefaults.standard.set(on ? NightAppearance.defaultTint : NightAppearance.white, forKey: "images.nightTint")
        return on ? "开启" : "关闭"
      },
      reset: {
        UserDefaults.standard.set(NightAppearance.white, forKey: "images.nightTint")
        return "关闭"
      }
    ))
    r.append(doubleSetting(key: "ui.toastOpacity", title: "提示不透明度", category: cat, defaultValue: 1.0, range: 0...1, keywords: "提示 弹窗 toast 透明"))
    r.append(boolSetting(key: "appearance.decorate", title: "显示头像挂件与装扮卡", category: cat, defaultValue: true, keywords: "挂件 装扮 头像"))
    r.append(boolSetting(key: "detail.dark", title: "视频详情页使用深色外观", category: cat, defaultValue: false, keywords: "视频页 深色 夜间"))
    return r
  }

  private func navigationDescriptors() -> [Descriptor] {
    let cat = "导航与动效"
    func navBool(
      key: String, title: String, keywords: String,
      get: @escaping (NavigationLayout) -> Bool,
      set: @escaping (inout NavigationLayout, Bool) -> Void,
      defaultVal: Bool
    ) -> Descriptor {
      Descriptor(
        key: key, title: title, category: cat, storageKey: NavigationLayout.key,
        kindHint: "bool (true=开启, false=关闭)", keywords: keywords,
        read: { get(NavigationLayout.current()) ? "开启" : "关闭" },
        write: { val in
          let b = try self.parseBool(val)
          var layout = NavigationLayout.current()
          set(&layout, b)
          try layout.save()
          return b ? "开启" : "关闭"
        },
        reset: {
          var layout = NavigationLayout.current()
          set(&layout, defaultVal)
          try? layout.save()
          return defaultVal ? "开启" : "关闭"
        }
      )
    }

    let motionOptions: [(Int, String)] = PageMotion.allCases.map { ($0.rawValue, $0.title) }
    let zoomOptions: [(Int, String)] = CardZoomStyle.allCases.map { ($0.rawValue, $0.title) }
    var r: [Descriptor] = []
    r.append(navBool(key: "navigation.collapseBottom", title: "滚动时收起底部导航栏", keywords: "dock 底部 导航栏 收起 tabbar", get: \.collapseBottom, set: { $0.collapseBottom = $1 }, defaultVal: true))
    r.append(navBool(key: "navigation.collapseTop", title: "滚动时收起首页搜索栏", keywords: "顶栏 搜索栏 收起", get: \.collapseTop, set: { $0.collapseTop = $1 }, defaultVal: true))
    r.append(navBool(key: "navigation.sidebar", title: "宽屏改用侧边栏", keywords: "侧边栏 sidebar iPad", get: \.sidebar, set: { $0.sidebar = $1 }, defaultVal: false))
    r.append(navBool(key: "navigation.directBack", title: "返回键直接回默认页", keywords: "返回 首页", get: \.directBack, set: { $0.directBack = $1 }, defaultVal: false))
    r.append(Descriptor(
      key: "navigation.launch", title: "默认启动栏目", category: cat, storageKey: NavigationLayout.key,
      kindHint: "string: home(首页) | dynamics(动态) | mine(我的)", keywords: "启动页 默认栏目 首页 动态 我的",
      read: { NavigationLayout.current().launch.title },
      write: { val in
        let s = (val.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let tab: MainTab
        switch s {
        case "home", "首页": tab = .home
        case "dynamics", "动态": tab = .dynamics
        case "mine", "我的": tab = .mine
        default: throw ServiceError("可选值：home(首页)、dynamics(动态)、mine(我的)")
        }
        var layout = NavigationLayout.current()
        if !layout.tabs.contains(tab) { layout.tabs.append(tab) }
        layout.launch = tab
        try layout.save()
        return tab.title
      },
      reset: {
        var layout = NavigationLayout.current()
        layout.launch = .home
        try? layout.save()
        return MainTab.home.title
      }
    ))
    r.append(boolSetting(
      key: HighRefreshRate.key, title: "强制 120Hz 高刷新率", category: cat, defaultValue: false,
      keywords: "120hz 高刷 帧率 ProMotion fps 流畅",
      onWrite: { HighRefreshRate.shared.set($0) }
    ))
    r.append(enumIntSetting(key: PageMotion.key, title: "页面过渡动画", category: cat, defaultValue: PageMotion.native.rawValue, options: motionOptions, keywords: "动画 转场 过渡 motion"))
    r.append(boolSetting(key: "layout.cardZoomEnabled", title: "卡片一镜到底展开动效", category: cat, defaultValue: true, keywords: "一镜到底 卡片 展开 转场 zoom"))
    r.append(enumIntSetting(key: CardZoomStyle.key, title: "视频卡片一镜到底缩放方式", category: cat, defaultValue: CardZoomStyle.system.rawValue, options: zoomOptions, keywords: "一镜到底 缩放 动效 封面 返回 zoom"))
    r.append(doubleSetting(key: "layout.interfaceScale", title: "界面缩放比例", category: cat, defaultValue: 1.0, range: 0.5...2.0, unit: "×", keywords: "缩放 大小 scale"))
    r.append(boolSetting(key: "ui.haptics", title: "触感反馈（震动）", category: cat, defaultValue: false, keywords: "震动 触感 haptic"))
    r.append(boolSetting(key: "ui.tabHaptics", title: "切换导航栏时震动", category: cat, defaultValue: false, keywords: "底栏 导航栏 震动 触感 tab haptic"))
    r.append(boolSetting(key: "ui.topBarGradientBlur", title: "顶栏渐变模糊", category: cat, defaultValue: false, keywords: "顶栏 渐变 模糊 毛玻璃 header blur"))
    r.append(boolSetting(key: "agent.showInProfile", title: "在「我的」显示 Agent 模式", category: cat, defaultValue: true, keywords: "我的 agent 入口 显示"))
    r.append(boolSetting(key: "agent.longPressTabBar", title: "长按底栏打开 Agent", category: cat, defaultValue: false, keywords: "长按 底栏 打开 agent 快捷"))
    r.append(boolSetting(key: "layout.horizontal", title: "使用横屏布局", category: cat, defaultValue: false, keywords: "横屏 平板 布局"))
    r.append(boolSetting(key: "layout.verticalMedia", title: "扩大竖屏视频画面", category: cat, defaultValue: false, keywords: "竖屏 扩大 画面"))
    return r
  }

  private func playbackDescriptors() -> [Descriptor] {
    var r = playbackBehaviorDescriptors()
    r += playbackQualityDescriptors()
    return r
  }

  private func playbackBehaviorDescriptors() -> [Descriptor] {
    let cat = "播放与音画"
    let engineOptions: [(String, String)] = PlaybackEngineKind.allCases.map { ($0.rawValue, $0.title) }
    let repeatOptions: [(Int, String)] = VideoRepeat.allCases.map { ($0.rawValue, $0.label) }
    let fitOptions: [(String, String)] = PictureFit.allCases.map { ($0.rawValue, $0.title) }
    let skipOptions: [(String, String)] = EpisodeSkipMode.allCases.map { ($0.rawValue, $0.title) }
    var r: [Descriptor] = []
    r.append(enumStringSetting(key: PlaybackEngineKind.key, title: "播放器内核", category: cat, defaultValue: PlaybackEngineKind.mpv.rawValue, options: engineOptions, keywords: "内核 mpv avplayer libmpv 播放器"))
    r.append(doubleSetting(key: "play.rate", title: "默认播放倍速", category: cat, defaultValue: 1.0, range: 0.25...5.0, unit: "×", keywords: "倍速 速度 speed rate"))
    r.append(boolSetting(key: "play.remember", title: "记住播放进度", category: cat, defaultValue: true, keywords: "进度 续播 remember"))
    r.append(boolSetting(key: "play.onEntry", title: "进入详情页自动播放", category: cat, defaultValue: true, keywords: "自动播放 autoplay"))
    r.append(boolSetting(key: "play.background", title: "进入后台继续播放", category: cat, defaultValue: false, keywords: "后台播放 熄屏 听视频 background"))
    r.append(boolSetting(key: "play.autoPiP", title: "切后台自动进入画中画", category: cat, defaultValue: false, keywords: "画中画 小窗 pip"))
    r.append(boolSetting(key: "play.pauseWhenBackground", title: "切到后台时暂停视频", category: cat, defaultValue: false, keywords: "后台 暂停"))
    r.append(boolSetting(key: "play.systemMedia", title: "锁屏与控制中心播放控件", category: cat, defaultValue: true, keywords: "锁屏 控制中心 音频"))
    r.append(boolSetting(key: "play.continuePart", title: "提示续播上次观看的分P", category: cat, defaultValue: true, keywords: "分P 续播"))
    r.append(boolSetting(key: "play.reverseFirst", title: "分P/合集倒序后从首集播放", category: cat, defaultValue: true, keywords: "倒序 合集 分P"))
    r.append(boolSetting(key: "play.temporaryPreferences", title: "播放器调整仅用于本次播放", category: cat, defaultValue: false, keywords: "临时 仅本次"))
    r.append(boolSetting(key: "play.preinitialize", title: "提前载入播放器", category: cat, defaultValue: false, keywords: "预加载 提前初始化"))
    r.append(boolSetting(key: "play.guestPublicHD", title: "游客免登录优先 1080P", category: cat, defaultValue: true, keywords: "游客 1080P 免登录"))
    r.append(enumIntSetting(key: VideoRepeat.key, title: "播完行为（连播/循环）", category: cat, defaultValue: VideoRepeat.pause.rawValue, options: repeatOptions, keywords: "循环 单曲循环 顺序 自动连播 播完暂停 repeat"))
    r.append(enumStringSetting(key: "play.gravity", title: "默认画面比例与填充", category: cat, defaultValue: PictureFit.fit.rawValue, options: fitOptions, keywords: "画面比例 填充 拉伸 裁切 16:9 4:3"))
    r.append(enumStringSetting(key: "play.episodeSkip", title: "番剧片头片尾跳过方式", category: cat, defaultValue: EpisodeSkipMode.once.rawValue, options: skipOptions, keywords: "跳过片头 片尾 OP ED 番剧"))
    return r
  }

  private func playbackQualityDescriptors() -> [Descriptor] {
    let cat = "播放与音画"
    let videoQualityOptions: [(Int, String)] = [
      (0, "自动最高"), (127, "8K 超高清"), (126, "杜比视界"), (125, "HDR 真彩"),
      (120, "4K 超清"), (116, "1080P60"), (112, "1080P+高码率"),
      (80, "1080P 高清"), (64, "720P 高清"), (32, "480P 清晰"), (16, "360P 流畅")
    ]
    let audioQualityOptions: [(Int, String)] = [
      (0, "自动最高"), (30251, "Hi-Res 无损"), (30250, "杜比全景声"),
      (30280, "192K 高音质"), (30232, "132K 标准"), (30216, "64K 省流")
    ]
    func mediaQualityDescriptor(
      key: String, title: String, keywords: String, options: [(Int, String)],
      get: @escaping (NetworkMediaRules) -> Int,
      set: @escaping (inout NetworkMediaRules, Int) -> Void,
      defaultVal: Int
    ) -> Descriptor {
      let hint = "int/string: " + options.map { "\($0.0)(\($0.1))" }.joined(separator: " | ")
      func fmt(_ id: Int) -> String { options.first(where: { $0.0 == id })?.1 ?? "\(id)" }
      return Descriptor(
        key: key, title: title, category: cat, storageKey: NetworkMediaRules.key,
        kindHint: hint, keywords: keywords,
        read: { fmt(get(NetworkMediaRules.current())) },
        write: { val in
          var chosen: Int?
          if let n = val.intValue, options.contains(where: { $0.0 == n }) {
            chosen = n
          } else if let s = val.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            chosen = options.first(where: { $0.1.lowercased().contains(s) || s.contains($0.1.lowercased()) })?.0
          }
          guard let id = chosen else { throw ServiceError("无效画质/音质，可选：\(hint)") }
          var rules = NetworkMediaRules.current()
          set(&rules, id)
          try rules.save()
          return fmt(id)
        },
        reset: {
          var rules = NetworkMediaRules.current()
          set(&rules, defaultVal)
          try? rules.save()
          return fmt(defaultVal)
        }
      )
    }

    let upscaleOptions: [(Int, String)] = UpscaleMode.allCases.map { ($0.rawValue, $0.label) }
    let captionOptions: [(Int, String)] = [(0, "默认关闭"), (1, "优先人工字幕"), (2, "跳过 AI 字幕"), (3, "静音时允许 AI 字幕")]
    let progressOptions: [(Int, String)] = [(0, "始终显示"), (1, "始终隐藏"), (2, "仅全屏显示"), (3, "仅内嵌显示")]
    var r: [Descriptor] = []
    r.append(mediaQualityDescriptor(key: "media.wifiVideo", title: "Wi-Fi 默认视频画质", keywords: "wifi 画质 分辨率 4K 1080P 8K", options: videoQualityOptions, get: \.wifiVideo, set: { $0.wifiVideo = $1 }, defaultVal: 127))
    r.append(mediaQualityDescriptor(key: "media.cellVideo", title: "移动网络默认视频画质", keywords: "流量 蜂窝 4G 5G 画质 分辨率", options: videoQualityOptions, get: \.cellVideo, set: { $0.cellVideo = $1 }, defaultVal: 80))
    r.append(mediaQualityDescriptor(key: "media.wifiAudio", title: "Wi-Fi 默认音质", keywords: "wifi 音质 无损 Hi-Res 杜比", options: audioQualityOptions, get: \.wifiAudio, set: { $0.wifiAudio = $1 }, defaultVal: 30251))
    r.append(mediaQualityDescriptor(key: "media.cellAudio", title: "移动网络默认音质", keywords: "流量 蜂窝 音质", options: audioQualityOptions, get: \.cellAudio, set: { $0.cellAudio = $1 }, defaultVal: 30280))
    r.append(boolSetting(key: "decoder.hardware", title: "使用硬件解码", category: cat, defaultValue: true, keywords: "硬解 硬件解码 功耗 decoder"))
    r.append(doubleSetting(key: "audio.gainPercent", title: "播放器音量增益", category: cat, defaultValue: 100, range: 100...300, unit: "%", keywords: "音量 增益 放大"))
    r.append(enumIntSetting(key: UpscaleSession.key, title: "番剧与国创超分辨率", category: cat, defaultValue: 0, options: upscaleOptions, keywords: "超分 超分辨率 Anime4K 画质增强"))
    r.append(enumIntSetting(key: "caption.preference", title: "默认字幕偏好", category: cat, defaultValue: 0, options: captionOptions, keywords: "字幕 自动字幕 CC subtitle"))
    r.append(doubleSetting(key: "play.subtitleSize", title: "字幕字号", category: cat, defaultValue: 16, range: 10...48, keywords: "字幕 字体 大小"))
    r.append(enumIntSetting(key: "player.bottomProgress", title: "底部常驻进度条", category: cat, defaultValue: 0, options: progressOptions, keywords: "进度条 底部进度条"))
    r.append(boolSetting(key: "player.edgeToEdge", title: "播放画面延伸到屏幕边缘", category: cat, defaultValue: false, keywords: "全面屏 边缘 安全区"))
    r.append(boolSetting(key: "player.shrink", title: "双指捏合缩小画面", category: cat, defaultValue: true, keywords: "双指 缩放"))
    return r
  }

  private func detailAndGestureDescriptors() -> [Descriptor] {
    let cat = "详情与手势"
    var r: [Descriptor] = []
    r.append(boolSetting(key: "detail.summary", title: "详情页显示 AI 视频总结", category: cat, defaultValue: false, keywords: "AI 总结 摘要"))
    r.append(boolSetting(key: "detail.chapters", title: "详情页显示视频章节", category: cat, defaultValue: true, keywords: "章节 分段 看点"))
    r.append(boolSetting(key: "detail.related", title: "详情页显示相关推荐", category: cat, defaultValue: true, keywords: "相关推荐 相关视频"))
    r.append(boolSetting(key: "detail.replies", title: "详情页显示评论入口", category: cat, defaultValue: true, keywords: "评论 入口"))
    r.append(boolSetting(key: "detail.online", title: "显示正在观看人数", category: cat, defaultValue: false, keywords: "在线人数 观看人数"))
    r.append(boolSetting(key: "detail.argue", title: "显示视频争议提示", category: cat, defaultValue: true, keywords: "争议 警告 提示"))
    r.append(boolSetting(key: "detail.expandIntro", title: "默认展开视频简介", category: cat, defaultValue: false, keywords: "简介 展开"))
    r.append(boolSetting(key: "detail.coinLike", title: "投币时同时点赞", category: cat, defaultValue: false, keywords: "投币 点赞"))
    r.append(boolSetting(key: "detail.quickFav", title: "开启快速收藏", category: cat, defaultValue: false, keywords: "快速收藏 一键收藏"))
    r.append(boolSetting(key: "player.seekPreview", title: "拖动进度条预览缩略图", category: cat, defaultValue: true, keywords: "缩略图 预览 拖动"))
    r.append(boolSetting(key: "player.trend", title: "显示高能进度条", category: cat, defaultValue: false, keywords: "高能 进度条 弹幕曲线"))
    r.append(boolSetting(key: "player.quickDouble", title: "双击左右快进快退", category: cat, defaultValue: false, keywords: "双击 快进 快退"))
    r.append(doubleSetting(key: "player.seekStep", title: "双击快进/快退时长", category: cat, defaultValue: 10, range: 1...180, unit: "秒", keywords: "快进 快退 秒数"))
    r.append(boolSetting(key: "player.slideLevels", title: "上下滑动调节亮度与音量", category: cat, defaultValue: true, keywords: "滑动 亮度 音量 手势"))
    r.append(boolSetting(key: "player.doubleSpeed", title: "长按使用当前倍速的两倍", category: cat, defaultValue: false, keywords: "长按 倍速 2倍"))
    r.append(doubleSetting(key: "player.holdSpeed", title: "长按固定倍速", category: cat, defaultValue: 3.0, range: 1.25...8.0, unit: "×", keywords: "长按 倍速 3倍"))
    r.append(boolSetting(key: "theater.autoEnter", title: "开始播放时自动进入全屏", category: cat, defaultValue: false, keywords: "自动全屏 全屏"))
    r.append(boolSetting(key: "theater.autoExit", title: "播完自动退出全屏", category: cat, defaultValue: true, keywords: "退出全屏"))
    r.append(boolSetting(key: "theater.swipe", title: "上下滑动切换全屏", category: cat, defaultValue: true, keywords: "滑动 全屏 手势"))
    r.append(boolSetting(key: "theater.reverseSwipe", title: "反转全屏滑动手势方向", category: cat, defaultValue: false, keywords: "反转 手势 全屏"))
    r.append(boolSetting(key: "theater.battery", title: "全屏显示电量", category: cat, defaultValue: true, keywords: "电量 全屏"))
    r.append(boolSetting(key: "theater.actionBar", title: "全屏显示点赞投币收藏", category: cat, defaultValue: true, keywords: "全屏 三连 点赞"))
    r.append(boolSetting(key: "theater.lockButton", title: "全屏显示锁定按钮", category: cat, defaultValue: true, keywords: "锁屏 锁定按钮"))
    r.append(boolSetting(key: "theater.captureButton", title: "全屏显示截图按钮", category: cat, defaultValue: true, keywords: "截图 按钮"))
    return r
  }

  private func sponsorDescriptors() -> [Descriptor] {
    let cat = "空降助手"
    var r: [Descriptor] = []
    r.append(boolSetting(key: "sponsor.enabled", title: "启用空降助手（自动跳过广告/赞助）", category: cat, defaultValue: false, keywords: "空降 跳过 广告 恰饭 sponsorblock"))
    r.append(boolSetting(key: SponsorNodeMonitor.autoFailoverKey, title: "空降节点失败自动跳过并切换", category: cat, defaultValue: true, keywords: "空降 节点 多地址 故障转移 自动切换 failover"))
    r.append(Descriptor(
      key: "sponsor.auto", title: "自动跳过赞助片段", category: cat, storageKey: SponsorRules.key,
      kindHint: "bool (true=自动跳过, false=手动跳过)", keywords: "自动跳过 广告 赞助",
      read: { SponsorRules.current().padded().modes[0] <= 1 ? "开启" : "关闭" },
      write: { val in
        let b = try self.parseBool(val)
        var rules = SponsorRules.current().padded()
        rules.modes[0] = b ? 0 : 2
        try rules.save()
        UserDefaults.standard.set(b, forKey: "sponsor.auto")
        return b ? "开启" : "关闭"
      },
      reset: {
        var rules = SponsorRules.current().padded()
        rules.modes[0] = 1
        try? rules.save()
        UserDefaults.standard.removeObject(forKey: "sponsor.auto")
        return "跳过一次"
      }
    ))
    r.append(Descriptor(
      key: "sponsor.toast", title: "空降跳过时显示提示", category: cat, storageKey: SponsorRules.key,
      kindHint: "bool (true=显示, false=隐藏)", keywords: "空降 提示 toast",
      read: { SponsorRules.current().toast ? "开启" : "关闭" },
      write: { val in
        let b = try self.parseBool(val)
        var rules = SponsorRules.current()
        rules.toast = b
        try rules.save()
        return b ? "开启" : "关闭"
      },
      reset: {
        var rules = SponsorRules.current()
        rules.toast = true
        try? rules.save()
        return "开启"
      }
    ))
    r.append(Descriptor(
      key: "sponsor.minimum", title: "最短自动跳过时长（秒）", category: cat, storageKey: SponsorRules.key,
      kindHint: "number (0...120 秒)", keywords: "空降 最短 时长",
      read: { "\(SponsorRules.current().minimum.formatted())秒" },
      write: { val in
        guard let n = val.doubleValue, n.isFinite, (0...120).contains(n) else {
          throw ServiceError("时长需在 0...120 秒之间")
        }
        var rules = SponsorRules.current()
        rules.minimum = n
        try rules.save()
        return "\(n.formatted())秒"
      },
      reset: {
        var rules = SponsorRules.current()
        rules.minimum = 0
        try? rules.save()
        return "0秒"
      }
    ))
    return r
  }

  private func danmakuDescriptors() -> [Descriptor] {
    let cat = "弹幕"
    func dmStyleBool(
      key: String, title: String, keywords: String,
      get: @escaping (DanmakuStyle) -> Bool,
      set: @escaping (inout DanmakuStyle, Bool) -> Void,
      defaultVal: Bool
    ) -> Descriptor {
      Descriptor(
        key: key, title: title, category: cat, storageKey: DanmakuStyle.key,
        kindHint: "bool (true=开启, false=关闭)", keywords: keywords,
        read: {
          let style = DanmakuStyle.decode(UserDefaults.standard.data(forKey: DanmakuStyle.key) ?? Data())
          return get(style) ? "开启" : "关闭"
        },
        write: { val in
          let b = try self.parseBool(val)
          var style = DanmakuStyle.decode(UserDefaults.standard.data(forKey: DanmakuStyle.key) ?? Data())
          set(&style, b)
          try style.save()
          return b ? "开启" : "关闭"
        },
        reset: {
          var style = DanmakuStyle.decode(UserDefaults.standard.data(forKey: DanmakuStyle.key) ?? Data())
          set(&style, defaultVal)
          try? style.save()
          return defaultVal ? "开启" : "关闭"
        }
      )
    }

    var r: [Descriptor] = []
    r.append(boolSetting(key: "video.danmaku.enabled", title: "默认显示弹幕", category: cat, defaultValue: true, keywords: "弹幕 开关 danmaku"))
    r.append(boolSetting(key: "dm.tap", title: "点按弹幕时悬停操作", category: cat, defaultValue: true, keywords: "点按 弹幕 悬停"))
    r.append(boolSetting(key: "dm.quietPiP", title: "画中画时屏蔽弹幕", category: cat, defaultValue: false, keywords: "画中画 弹幕 小窗"))
    r.append(doubleSetting(key: "dm.opacity", title: "弹幕不透明度", category: cat, defaultValue: 1.0, range: 0...1, keywords: "弹幕 透明 半透明 opacity"))
    r.append(doubleSetting(key: "dm.area", title: "滚动弹幕显示区域比例", category: cat, defaultValue: 0.5, range: 0.1...1.0, keywords: "弹幕 区域 范围 半屏 顶部 area"))
    r.append(doubleSetting(key: "dm.fontSize", title: "内嵌弹幕字号", category: cat, defaultValue: 15, range: 10...36, keywords: "弹幕 字号 大小"))
    r.append(doubleSetting(key: "dm.fullFontSize", title: "全屏弹幕字号", category: cat, defaultValue: 18, range: 10...44, keywords: "全屏 弹幕 字号"))
    r.append(stringSetting(key: "dm.blocked", title: "弹幕屏蔽关键词（换行分隔）", category: cat, hint: "string (多个关键词用换行分隔)", keywords: "弹幕 屏蔽 关键词 剧透 过滤"))
    r.append(dmStyleBool(key: "dm.hideScroll", title: "屏蔽滚动弹幕", keywords: "屏蔽 滚动 弹幕", get: \.hideScroll, set: { $0.hideScroll = $1 }, defaultVal: false))
    r.append(dmStyleBool(key: "dm.hideTop", title: "屏蔽顶部弹幕", keywords: "屏蔽 顶部 弹幕", get: \.hideTop, set: { $0.hideTop = $1 }, defaultVal: false))
    r.append(dmStyleBool(key: "dm.hideBottom", title: "屏蔽底部弹幕", keywords: "屏蔽 底部 弹幕", get: \.hideBottom, set: { $0.hideBottom = $1 }, defaultVal: false))
    r.append(dmStyleBool(key: "dm.hideSpecial", title: "屏蔽高级/特殊弹幕", keywords: "屏蔽 高级 特殊 弹幕", get: \.hideSpecial, set: { $0.hideSpecial = $1 }, defaultVal: false))
    r.append(dmStyleBool(key: "dm.monochrome", title: "仅显示白色弹幕（屏蔽彩色）", keywords: "彩色 白色 纯白 弹幕", get: \.monochrome, set: { $0.monochrome = $1 }, defaultVal: false))
    r.append(dmStyleBool(key: "dm.merge", title: "合并重复刷屏弹幕", keywords: "合并 重复 刷屏 弹幕", get: \.merge, set: { $0.merge = $1 }, defaultVal: false))
    r.append(dmStyleBool(key: "dm.dense", title: "允许海量密集弹幕", keywords: "海量 密集 弹幕", get: \.dense, set: { $0.dense = $1 }, defaultVal: false))
    r.append(Descriptor(
      key: "dm.duration", title: "滚动弹幕停留时长（秒，越大越慢）", category: cat, storageKey: DanmakuStyle.key,
      kindHint: "number (1...50 秒)", keywords: "弹幕 速度 滚动 时长",
      read: { "\(DanmakuStyle.decode(UserDefaults.standard.data(forKey: DanmakuStyle.key) ?? Data()).duration.formatted())秒" },
      write: { val in
        guard let n = val.doubleValue, n.isFinite, (1...50).contains(n) else { throw ServiceError("需在 1...50 秒范围内") }
        var style = DanmakuStyle.decode(UserDefaults.standard.data(forKey: DanmakuStyle.key) ?? Data())
        style.duration = n
        try style.save()
        return "\(n.formatted())秒"
      },
      reset: {
        var style = DanmakuStyle.decode(UserDefaults.standard.data(forKey: DanmakuStyle.key) ?? Data())
        style.duration = 7.0
        try? style.save()
        return "7秒"
      }
    ))
    r.append(Descriptor(
      key: "dm.minimumWeight", title: "弹幕智能云屏蔽等级", category: cat, storageKey: DanmakuStyle.key,
      kindHint: "integer (0...11，越高屏蔽越严)", keywords: "屏蔽 等级 权重 过滤 弹幕",
      read: { "\(DanmakuStyle.decode(UserDefaults.standard.data(forKey: DanmakuStyle.key) ?? Data()).minimumWeight)级" },
      write: { val in
        guard let n = val.intValue, (0...11).contains(n) else { throw ServiceError("需在 0...11 之间") }
        var style = DanmakuStyle.decode(UserDefaults.standard.data(forKey: DanmakuStyle.key) ?? Data())
        style.minimumWeight = n
        try style.save()
        return "\(n)级"
      },
      reset: {
        var style = DanmakuStyle.decode(UserDefaults.standard.data(forKey: DanmakuStyle.key) ?? Data())
        style.minimumWeight = 0
        try? style.save()
        return "0级"
      }
    ))
    return r
  }

  private func contentFilterDescriptors() -> [Descriptor] {
    let cat = "内容与过滤"
    func recInt(
      key: String, title: String, range: ClosedRange<Int>, unit: String, keywords: String,
      get: @escaping (RecommendationRules) -> Int,
      set: @escaping (inout RecommendationRules, Int) -> Void
    ) -> Descriptor {
      Descriptor(
        key: key, title: title, category: cat, storageKey: RecommendationRules.key,
        kindHint: "integer (\(range.lowerBound)...\(range.upperBound)\(unit))", keywords: keywords,
        read: { "\(get(RecommendationRules.current()))\(unit)" },
        write: { val in
          guard let n = val.intValue, range.contains(n) else { throw ServiceError("需在 \(range.lowerBound)...\(range.upperBound) 范围内") }
          var rules = RecommendationRules.current()
          set(&rules, n)
          try rules.save()
          return "\(n)\(unit)"
        },
        reset: {
          var rules = RecommendationRules.current()
          set(&rules, 0)
          try? rules.save()
          return "0\(unit)"
        }
      )
    }

    var r: [Descriptor] = []
    r.append(boolSetting(key: HomeCardStyle.singleColumnKey, title: "首页单列模式", category: cat, defaultValue: false, keywords: "单列 首页 卡片 排版"))
    r.append(boolSetting(key: HomeCardStyle.borderlessKey, title: "无边框视频卡片", category: cat, defaultValue: false, keywords: "无边框 卡片 首页 极简"))
    r.append(enumStringSetting(key: HomeCardStyle.coverAspectKey, title: "首页卡片封面比例", category: cat, defaultValue: "4:3", options: [("4:3", "4:3"), ("16:10", "16:10"), ("16:9", "16:9")], keywords: "封面 比例 4:3 16:9 16:10 裁切"))
    r.append(boolSetting(key: HomeCardStyle.showDateKey, title: "卡片显示发布日期", category: cat, defaultValue: false, keywords: "发布日期 时间 卡片 首页"))
    r.append(boolSetting(key: "feed.mobile", title: "首页使用移动端推荐流", category: cat, defaultValue: true, keywords: "推荐 首页 app端 web端"))
    r.append(boolSetting(key: "feed.keepPrevious", title: "下拉刷新保留上次推荐内容", category: cat, defaultValue: true, keywords: "推荐 刷新 保留 换一批"))
    r.append(boolSetting(key: "feed.featuredFirst", title: "首页首个推荐使用大卡片", category: cat, defaultValue: false, keywords: "大卡片 首页 布局"))
    r.append(boolSetting(key: "feed.hotEntrances", title: "热门页显示榜单快捷入口", category: cat, defaultValue: false, keywords: "热门 每周必看 排行榜"))
    r.append(recInt(key: "rec.minimumSeconds", title: "推荐视频最短时长过滤", range: 0...36000, unit: "秒", keywords: "过滤 短视频 时长 推荐", get: \.minimumSeconds, set: { $0.minimumSeconds = $1 }))
    r.append(recInt(key: "rec.maxAgeDays", title: "推荐视频最大发布天数（0=不限）", range: 0...3650, unit: "天", keywords: "发布时间 过滤 旧视频 推荐 天数", get: \.maxAgeDays, set: { $0.maxAgeDays = $1 }))
    r.append(recInt(key: "rec.minimumViews", title: "推荐视频最低播放量过滤", range: 0...100_000_000, unit: "次", keywords: "过滤 播放量 低播放 推荐", get: \.minimumViews, set: { $0.minimumViews = $1 }))
    r.append(recInt(key: "rec.minimumLikePercent", title: "推荐视频最低点赞率过滤", range: 0...100, unit: "%", keywords: "过滤 点赞率 推荐", get: \.minimumLikePercent, set: { $0.minimumLikePercent = $1 }))
    r.append(Descriptor(
      key: "rec.hidePortrait", title: "首页推荐不显示竖屏视频", category: cat, storageKey: RecommendationRules.key,
      kindHint: "bool", keywords: "竖屏 短视频 过滤 推荐 屏蔽",
      read: { RecommendationRules.current().hidePortrait ? "开启" : "关闭" },
      write: { val in
        let b = try self.parseBool(val)
        var rules = RecommendationRules.current()
        rules.hidePortrait = b
        try rules.save()
        return b ? "开启" : "关闭"
      },
      reset: {
        var rules = RecommendationRules.current()
        rules.hidePortrait = false
        try? rules.save()
        return "关闭"
      }
    ))
    r.append(Descriptor(
      key: "rec.titlePattern", title: "屏蔽推荐标题关键词/正则", category: cat, storageKey: RecommendationRules.key,
      kindHint: "string (正则表达式，如 营销号|标题党)", keywords: "推荐 屏蔽 标题 关键词 正则",
      read: {
        let s = RecommendationRules.current().titlePattern
        return s.isEmpty ? "（空）" : s
      },
      write: { val in
        var rules = RecommendationRules.current()
        rules.titlePattern = val.stringValue ?? ""
        try rules.save()
        return rules.titlePattern.isEmpty ? "（已清空）" : rules.titlePattern
      },
      reset: {
        var rules = RecommendationRules.current()
        rules.titlePattern = ""
        try? rules.save()
        return "（空）"
      }
    ))
    r.append(Descriptor(
      key: "rec.zonePattern", title: "屏蔽推荐分区关键词/正则", category: cat, storageKey: RecommendationRules.key,
      kindHint: "string (正则表达式)", keywords: "推荐 屏蔽 分区 关键词",
      read: {
        let s = RecommendationRules.current().zonePattern
        return s.isEmpty ? "（空）" : s
      },
      write: { val in
        var rules = RecommendationRules.current()
        rules.zonePattern = val.stringValue ?? ""
        try rules.save()
        return rules.zonePattern.isEmpty ? "（已清空）" : rules.zonePattern
      },
      reset: {
        var rules = RecommendationRules.current()
        rules.zonePattern = ""
        try? rules.save()
        return "（空）"
      }
    ))
    r.append(Descriptor(
      key: "rec.exemptFollowed", title: "推荐过滤豁免已关注 UP 主", category: cat, storageKey: RecommendationRules.key,
      kindHint: "bool", keywords: "推荐 过滤 豁免 关注",
      read: { RecommendationRules.current().exemptFollowed ? "开启" : "关闭" },
      write: { val in
        let b = try self.parseBool(val)
        var rules = RecommendationRules.current()
        rules.exemptFollowed = b
        try rules.save()
        return b ? "开启" : "关闭"
      },
      reset: {
        var rules = RecommendationRules.current()
        rules.exemptFollowed = true
        try? rules.save()
        return "开启"
      }
    ))
    r.append(boolSetting(key: "discovery.pgcTimeline", title: "番剧首页显示更新日历", category: cat, defaultValue: true, keywords: "番剧 时间表 更新日历"))
    r.append(boolSetting(key: "creator.shop", title: "UP 主空间显示小店", category: cat, defaultValue: false, keywords: "空间 小店 带货"))
    return r
  }

  private func replyAndDynamicDescriptors() -> [Descriptor] {
    let cat = "评论与动态"
    func replyRuleBool(
      key: String, title: String, keywords: String,
      get: @escaping (ReplyFilterRules) -> Bool,
      set: @escaping (inout ReplyFilterRules, Bool) -> Void
    ) -> Descriptor {
      Descriptor(
        key: key, title: title, category: cat, storageKey: ReplyFilterRules.key,
        kindHint: "bool", keywords: keywords,
        read: { get(ReplyFilterRules.current()) ? "开启" : "关闭" },
        write: { val in
          let b = try self.parseBool(val)
          var rules = ReplyFilterRules.current()
          set(&rules, b)
          try rules.save()
          return b ? "开启" : "关闭"
        },
        reset: {
          var rules = ReplyFilterRules.current()
          set(&rules, false)
          try? rules.save()
          return "关闭"
        }
      )
    }

    let replySortOptions: [(Int, String)] = [(0, "按时间"), (1, "按热度")]
    let dynamicFeedOptions: [(Int, String)] = [(0, "全部"), (1, "投稿视频"), (2, "番剧"), (3, "专栏")]
    var r: [Descriptor] = []
    r.append(doubleSetting(key: ReplyTypography.scaleKey, title: "评论字号缩放", category: cat, defaultValue: 1.0, range: ReplyTypography.range, keywords: "评论 字体 字号 大小 缩放"))
    r.append(enumIntSetting(key: "reply.mainSort", title: "评论区默认排序", category: cat, defaultValue: 1, options: replySortOptions, keywords: "评论 排序 热门 最新"))
    r.append(boolSetting(key: "reply.openFirst", title: "进入视频默认展示评论区", category: cat, defaultValue: false, keywords: "默认 评论区"))
    r.append(boolSetting(key: "reply.edgeDismiss", title: "评论页支持侧滑返回", category: cat, defaultValue: true, keywords: "评论 侧滑 返回"))
    r.append(boolSetting(key: "reply.composerAutoHide", title: "滚动评论时隐藏发评按钮", category: cat, defaultValue: true, keywords: "发评论 悬浮按钮"))
    r.append(boolSetting(key: "reply.wordSearch", title: "显示评论区关键词蓝字搜索", category: cat, defaultValue: false, keywords: "评论 蓝字 搜索词"))
    r.append(replyRuleBool(key: "reply.filterGoods", title: "屏蔽带货/广告评论", keywords: "评论 带货 广告 屏蔽", get: \.goods, set: { $0.goods = $1 }))
    r.append(replyRuleBool(key: "reply.filterMentionsOnly", title: "屏蔽只包含 @ 的评论", keywords: "评论 @ 屏蔽", get: \.mentionsOnly, set: { $0.mentionsOnly = $1 }))
    r.append(replyRuleBool(key: "reply.filterDuplicateIntro", title: "屏蔽复制视频简介的评论", keywords: "评论 简介 复制", get: \.duplicateIntro, set: { $0.duplicateIntro = $1 }))
    r.append(Descriptor(
      key: "reply.filterPattern", title: "评论屏蔽关键词/正则", category: cat, storageKey: ReplyFilterRules.key,
      kindHint: "string (正则表达式)", keywords: "评论 屏蔽 关键词 正则",
      read: {
        let s = ReplyFilterRules.current().pattern
        return s.isEmpty ? "（空）" : s
      },
      write: { val in
        var rules = ReplyFilterRules.current()
        rules.pattern = val.stringValue ?? ""
        try rules.save()
        return rules.pattern.isEmpty ? "（已清空）" : rules.pattern
      },
      reset: {
        var rules = ReplyFilterRules.current()
        rules.pattern = ""
        try? rules.save()
        return "（空）"
      }
    ))
    r.append(enumIntSetting(key: "social.defaultFeed", title: "动态页默认分类", category: cat, defaultValue: 0, options: dynamicFeedOptions, keywords: "动态 分类 默认"))
    r.append(boolSetting(key: "social.hideGoods", title: "隐藏动态中的带货推广", category: cat, defaultValue: false, keywords: "动态 带货 广告 隐藏"))
    r.append(boolSetting(key: "social.waterfall", title: "动态使用双列瀑布流", category: cat, defaultValue: false, keywords: "动态 瀑布流 双列"))
    r.append(boolSetting(key: "social.interaction", title: "动态卡片显示互动摘要", category: cat, defaultValue: true, keywords: "动态 互动 热评"))
    r.append(boolSetting(key: "social.allFollowed", title: "动态页显示全部已关注 UP 主", category: cat, defaultValue: false, keywords: "动态 全部关注 UP主"))
    r.append(boolSetting(key: "social.expandLive", title: "动态页展开正在直播的 UP 主", category: cat, defaultValue: false, keywords: "动态 直播 展开"))
    r.append(stringSetting(key: "social.dynamicRegex", title: "动态屏蔽正则表达式", category: cat, hint: "string (正则表达式)", keywords: "动态 屏蔽 正则 过滤"))
    return r
  }

  private func searchAndNoticeDescriptors() -> [Descriptor] {
    let cat = "搜索与提醒"
    let badgeOptions: [(Int, String)] = [(0, "隐藏"), (1, "红点"), (2, "数字")]
    var r: [Descriptor] = []
    r.append(boolSetting(key: "search.defaultWord", title: "显示搜索框默认词", category: cat, defaultValue: false, keywords: "搜索 默认词 推荐词"))
    r.append(boolSetting(key: "search.hot", title: "显示热搜榜", category: cat, defaultValue: true, keywords: "搜索 热搜 大家都在搜"))
    r.append(boolSetting(key: "search.picks", title: "显示猜你想搜", category: cat, defaultValue: true, keywords: "搜索 猜你想搜 搜索发现"))
    r.append(boolSetting(key: "search.suggest", title: "输入时显示搜索建议", category: cat, defaultValue: true, keywords: "搜索 建议 联想"))
    r.append(boolSetting(key: "search.save", title: "保存搜索历史记录", category: cat, defaultValue: true, keywords: "搜索 历史 记录"))
    r.append(enumIntSetting(key: "badge.dynamicMode", title: "动态未读角标样式", category: cat, defaultValue: 2, options: badgeOptions, keywords: "角标 红点 动态 未读"))
    r.append(enumIntSetting(key: "badge.messageMode", title: "消息未读角标样式", category: cat, defaultValue: 2, options: badgeOptions, keywords: "角标 红点 消息 未读"))
    r.append(boolSetting(key: "badge.periodic", title: "定时检查动态未读更新", category: cat, defaultValue: true, keywords: "定时 刷新 未读"))
    r.append(intSetting(key: "badge.minutes", title: "未读检查间隔", category: cat, defaultValue: 5, range: 1...1440, unit: "分钟", keywords: "未读 间隔 分钟"))
    r.append(boolSetting(key: "inbox.hideLikes", title: "隐藏「收到的赞」提醒", category: cat, defaultValue: false, keywords: "消息 点赞 隐藏"))
    r.append(boolSetting(key: "vip.autoExperience", title: "每日自动领取大会员经验", category: cat, defaultValue: true, keywords: "大会员 经验 自动领取 签到"))
    return r
  }

  private func systemDescriptors() -> [Descriptor] {
    let cat = "网络与系统"
    var r: [Descriptor] = []
    r.append(intSetting(key: "images.quality", title: "缩略图图片质量", category: cat, defaultValue: 10, range: 1...100, keywords: "图片 质量 缩略图 省流"))
    r.append(intSetting(key: "images.previewQuality", title: "大图预览质量", category: cat, defaultValue: 100, range: 1...100, keywords: "图片 大图 清晰度"))
    r.append(boolSetting(key: "images.live", title: "以动态形式预览实况照片", category: cat, defaultValue: true, keywords: "实况照片 live photo"))
    r.append(boolSetting(key: "images.silentSave", title: "保存图片时隐藏进度弹窗", category: cat, defaultValue: false, keywords: "图片 静默下载"))
    r.append(boolSetting(key: "live.medal", title: "直播间显示粉丝勋章", category: cat, defaultValue: true, keywords: "直播 勋章 粉丝牌"))
    r.append(boolSetting(key: "live.paidFullscreen", title: "全屏直播显示醒目留言", category: cat, defaultValue: true, keywords: "直播 SC 醒目留言"))
    r.append(boolSetting(key: "web.external", title: "网页链接默认用外部浏览器打开", category: cat, defaultValue: false, keywords: "浏览器 Safari 外部打开"))
    r.append(boolSetting(key: "network.negotiateHTTP2", title: "启用 HTTP/2 协议", category: cat, defaultValue: false, keywords: "http2 网络"))
    r.append(boolSetting(key: "vod.speedTest", title: "选线页面进入时自动测速", category: cat, defaultValue: true, keywords: "CDN 测速 线路"))
    r.append(boolSetting(key: "vod.independentAudio", title: "音频单独选线（解决部分无声）", category: cat, defaultValue: false, keywords: "音频 CDN 无声"))
    r.append(boolSetting(key: "updates.automatic", title: "启动时自动检查新版本", category: cat, defaultValue: true, keywords: "更新 新版本"))
    return r
  }
}
