import SwiftUI
import UniformTypeIdentifiers

// MARK: - 外观与界面

struct AppearanceSettingsPage: View {
  @AppStorage("appearance") private var appearance = "system"

  var body: some View {
    Form {
      Section("主题与布局") {
        Picker(selection: $appearance) {
          Text("跟随系统").tag("system")
          Text("浅色").tag("light")
          Text("深色").tag("dark")
        } label: {
          SettingsRowLabel(title: "外观模式", symbol: "circle.lefthalf.filled", color: .indigo)
        }
        .settingAnchor("SettingsView/外观模式")
        .piliCompactRowInsets()

        NavigationLink { DeferredPage { ThemePicker() } } label: {
          SettingsRowLabel(title: "主题颜色", symbol: "paintpalette.fill", color: .pink)
        }.settingAnchor("SettingsView/主题颜色").piliCompactRowInsets()

        NavigationLink { DeferredPage { NavigationLayoutPanel() } } label: {
          SettingsRowLabel(title: "导航布局", symbol: "rectangle.bottomthird.inset.filled", color: .blue)
        }.settingAnchor("SettingsView/导航布局").piliCompactRowInsets()

        NavigationLink { DeferredPage { InteractionScaleOptions() } } label: {
          SettingsRowLabel(title: "界面与手势", symbol: "hand.draw.fill", color: .blue)
        }.settingAnchor("SettingsView/界面与手势").piliCompactRowInsets()

        NavigationLink { DeferredPage { TypographyPanel() } } label: {
          SettingsRowLabel(title: "字体与字号", symbol: "textformat.size", color: .indigo)
        }.settingAnchor("SettingsView/字体与字号").piliCompactRowInsets()

        NavigationLink { DeferredPage { DisplayPanel() } } label: {
          SettingsRowLabel(title: "刷新率", symbol: "gauge.with.dots.needle.67percent", color: .orange)
        }.settingAnchor("SettingsView/刷新率").piliCompactRowInsets()
      }

      Section("深色与阅读") {
        NightSettings()
      }
    }
    .formStyle(.grouped)
    .piliCompactSettingsList()
    .navigationTitle("外观与界面")
    .navigationBarTitleDisplayMode(.inline)
  }
}

// MARK: - 播放与音画

struct PlaybackSettingsPage: View {
  @AppStorage("play.remember") private var remember = true
  @AppStorage("play.rate") private var rate = 1.0
  @AppStorage(SpeedPresets.key) private var speedData = Data()

  var body: some View {
    Form {
      Section("播放内核与画质") {
        NavigationLink { DeferredPage { PlaybackEngineSettings() } } label: {
          SettingsRowLabel(title: "播放器内核", symbol: "play.circle.fill", color: .blue)
        }.settingAnchor("SettingsView/播放器内核").piliCompactRowInsets()

        NavigationLink { DeferredPage { PlaybackOptionsView() } } label: {
          SettingsRowLabel(title: "画面与音轨", symbol: "play.rectangle.fill", color: .blue)
        }.settingAnchor("SettingsView/画面与音轨").piliCompactRowInsets()

        NavigationLink { DeferredPage { PlayerPreferencePanel() } } label: {
          SettingsRowLabel(title: "详情与播放控制", symbol: "slider.horizontal.3", color: .gray)
        }.settingAnchor("SettingsView/详情与播放控制").piliCompactRowInsets()
      }

      Section("倍速与进度") {
        Picker(selection: $rate) {
          ForEach(SpeedPresets.decode(speedData), id: \.self) {
            Text("\($0.formatted())×").tag($0)
          }
        } label: {
          SettingsRowLabel(title: "默认倍速", symbol: "gauge.with.dots.needle.50percent", color: .orange)
        }
        .settingAnchor("SettingsView/默认倍速")
        .piliCompactRowInsets()

        NavigationLink { DeferredPage { SpeedSettings() } } label: {
          SettingsRowLabel(title: "自定义播放倍速", symbol: "dial.medium.fill", color: .orange)
        }.settingAnchor("SettingsView/自定义播放倍速").piliCompactRowInsets()

        Toggle(isOn: $remember) {
          SettingsRowLabel(title: "记住播放进度", symbol: "bookmark.fill", color: .blue)
        }.settingAnchor("SettingsView/记住播放进度").piliCompactRowInsets()

        NavigationLink { DeferredPage { SponsorSettings() } } label: {
          SettingsRowLabel(title: "空降助手", symbol: "forward.end.fill", color: .purple)
        }.settingAnchor("SettingsView/空降助手").piliCompactRowInsets()
      }
    }
    .formStyle(.grouped)
    .piliCompactSettingsList()
    .navigationTitle("播放与音画")
    .navigationBarTitleDisplayMode(.inline)
  }
}

// MARK: - 弹幕设置

struct DanmakuSettingsPage: View {
  @AppStorage("video.danmaku.enabled") private var dm = true
  @AppStorage("dm.tap") private var tapDM = true
  @AppStorage("dm.opacity") private var opacity = 1.0
  @AppStorage("dm.area") private var area = 0.5
  @AppStorage("dm.blocked") private var blocked = ""

  var body: some View {
    Form {
      Section("基本开关") {
        Toggle(isOn: $dm) {
          SettingsRowLabel(title: "显示弹幕", symbol: "text.bubble.fill", color: .teal)
        }.settingAnchor("SettingsView/显示弹幕").piliCompactRowInsets()

        SettingToggle(title: "点按弹幕时悬停", symbol: "hand.tap.fill", color: .teal, isOn: $tapDM)
          .settingAnchor("SettingsView/点按弹幕时悬停").piliCompactRowInsets()
      }

      Section("显示范围与透明度") {
        SettingSlider(title: "弹幕不透明度", value: $opacity, range: 0...1, symbol: "circle.lefthalf.striped.horizontal", color: .teal)
          .settingAnchor("SettingsView/弹幕不透明度").piliCompactRowInsets()

        SettingSlider(title: "滚动弹幕区域", value: $area, range: 0.1...1, step: 0.1, symbol: "rectangle.tophalf.filled", color: .teal)
          .settingAnchor("SettingsView/滚动弹幕区域").piliCompactRowInsets()
      }

      Section("样式与屏蔽") {
        NavigationLink { DeferredPage { DanmakuStylePanel() } } label: {
          SettingsRowLabel(title: "弹幕样式与过滤", symbol: "textformat", color: .teal)
        }.settingAnchor("SettingsView/弹幕样式与过滤").piliCompactRowInsets()

        NavigationLink {
          SettingTextPage(title: "弹幕关键词屏蔽", footer: "每行一个关键词，弹幕包含任一关键词时不显示。", text: $blocked)
        } label: {
          HStack {
            SettingsRowLabel(title: "弹幕关键词屏蔽", symbol: "line.3.horizontal.decrease", color: .gray)
            Spacer()
            let n = blocked.split(whereSeparator: \.isNewline).filter { !$0.isEmpty }.count
            if n > 0 { Text("\(n) 个").font(.subheadline).foregroundStyle(.secondary) }
          }
        }.settingAnchor("SettingsView/弹幕关键词屏蔽").piliCompactRowInsets()
      }
    }
    .formStyle(.grouped)
    .piliCompactSettingsList()
    .navigationTitle("弹幕设置")
    .navigationBarTitleDisplayMode(.inline)
  }
}

// MARK: - 内容与浏览

struct ContentSettingsPage: View {
  @AppStorage("discovery.pgcTimeline") private var timeline = true
  @AppStorage("creator.shop") private var shop = false

  var body: some View {
    Form {
      Section("推荐与互动过滤") {
        NavigationLink { DeferredPage { RecommendationSettings() } } label: {
          SettingsRowLabel(title: "推荐过滤", symbol: "line.3.horizontal.decrease.circle.fill", color: .orange)
        }.settingAnchor("SettingsView/推荐过滤").piliCompactRowInsets()

        NavigationLink { DeferredPage { ReplyFilterPanel() } } label: {
          SettingsRowLabel(title: "评论设置", symbol: "bubble.left.fill", color: .teal)
        }.settingAnchor("SettingsView/评论设置").piliCompactRowInsets()

        NavigationLink { DeferredPage { CommunityFilterPanel() } } label: {
          SettingsRowLabel(title: "动态筛选", symbol: "person.2.fill", color: .blue)
        }.settingAnchor("SettingsView/动态筛选").piliCompactRowInsets()
      }

      Section("图片与直播") {
        NavigationLink { DeferredPage { GallerySettings() } } label: {
          SettingsRowLabel(title: "图片与实况照片", symbol: "photo.fill", color: .pink)
        }.settingAnchor("SettingsView/图片与实况照片").piliCompactRowInsets()

        NavigationLink { DeferredPage { SuperChatSettings() } } label: {
          SettingsRowLabel(title: "直播醒目留言", symbol: "text.bubble.fill", color: .purple)
        }.settingAnchor("SettingsView/直播醒目留言").piliCompactRowInsets()
      }

      Section("番剧与空间") {
        SettingToggle(title: "番剧首页显示更新日历", symbol: "calendar", color: .red, isOn: $timeline)
          .settingAnchor("SettingsView/番剧首页显示更新日历").piliCompactRowInsets()

        CreatorSectionPreference().piliCompactRowInsets()

        SettingToggle(title: "空间显示 UP 主的小店", symbol: "bag.fill", color: .orange, isOn: $shop)
          .settingAnchor("SettingsView/空间显示 UP 主的小店").piliCompactRowInsets()
      }
    }
    .formStyle(.grouped)
    .piliCompactSettingsList()
    .navigationTitle("内容与浏览")
    .navigationBarTitleDisplayMode(.inline)
  }
}

// MARK: - 搜索与提醒

struct SearchAndNoticeSettingsPage: View {
  @AppStorage("inbox.hideLikes") private var hideLikes = false
  @AppStorage("search.save") private var search = true
  @AppStorage("search.hot") private var hot = true
  @AppStorage("search.defaultWord") private var defaultWord = false
  @AppStorage("search.picks") private var picks = true
  @AppStorage("search.suggest") private var suggestions = true
  @State private var notice: String?

  var body: some View {
    Form {
      Section("消息提醒") {
        NavigationLink { DeferredPage { BadgePreferences() } } label: {
          SettingsRowLabel(title: "未读提醒", symbol: "bell.badge.fill", color: .red)
        }.settingAnchor("SettingsView/未读提醒").piliCompactRowInsets()

        SettingToggle(title: "隐藏收到的赞", symbol: "hand.thumbsup.fill", color: .pink, isOn: $hideLikes)
          .settingAnchor("SettingsView/隐藏收到的赞").piliCompactRowInsets()
      }

      Section("搜索体验") {
        SettingToggle(title: "显示搜索默认词", symbol: "text.magnifyingglass", color: .blue, isOn: $defaultWord)
          .settingAnchor("SettingsView/显示搜索默认词").piliCompactRowInsets()

        SettingToggle(title: "显示热搜", symbol: "flame.fill", color: .red, isOn: $hot)
          .settingAnchor("SettingsView/显示热搜").piliCompactRowInsets()

        SettingToggle(title: "显示猜你想搜", symbol: "sparkles", color: .purple, isOn: $picks)
          .settingAnchor("SettingsView/显示猜你想搜").piliCompactRowInsets()

        SettingToggle(title: "输入时显示搜索建议", symbol: "text.cursor", color: .gray, isOn: $suggestions)
          .settingAnchor("SettingsView/输入时显示搜索建议").piliCompactRowInsets()

        SettingToggle(title: "保存搜索记录", symbol: "clock.arrow.circlepath", color: .gray, isOn: $search)
          .settingAnchor("SettingsView/保存搜索记录").piliCompactRowInsets()

        Button(role: .destructive) {
          UserDefaults.standard.removeObject(forKey: "search.history")
          notice = "已清空搜索记录"
        } label: {
          SettingsRowLabel(title: "清空搜索记录", symbol: "trash.fill", color: .red)
        }.settingAnchor("SettingsView/清空搜索记录").piliCompactRowInsets()
      }
    }
    .formStyle(.grouped)
    .piliCompactSettingsList()
    .navigationTitle("搜索与提醒")
    .navigationBarTitleDisplayMode(.inline)
    .alert("搜索", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
      Button("好") {}
    } message: {
      Text(notice ?? "")
    }
  }
}

// MARK: - 账号与隐私

struct AccountPrivacySettingsPage: View {
  @AppStorage("vip.autoExperience") private var vipExperience = true

  var body: some View {
    Form {
      Section {
        NavigationLink { DeferredPage { SettingsAccountActions() } } label: {
          SettingsRowLabel(title: "切换与退出账号", symbol: "person.2.fill", color: .blue)
        }.piliCompactRowInsets()

        Toggle(isOn: $vipExperience) {
          SettingsRowLabel(title: "自动领取大会员经验", symbol: "crown.fill", color: .orange)
        }.settingAnchor("SettingsView/自动领取大会员经验").piliCompactRowInsets()

        NavigationLink { DeferredPage { DeviceIdentityPanel() } } label: {
          SettingsRowLabel(title: "客户端设备标识", symbol: "iphone.gen3", color: .gray)
        }.settingAnchor("SettingsView/客户端设备标识").piliCompactRowInsets()
      } footer: {
        Text("每天打开应用时为大会员账号领取一次每日经验，成功后会提示。")
      }
    }
    .formStyle(.grouped)
    .piliCompactSettingsList()
    .navigationTitle("账号与隐私")
    .navigationBarTitleDisplayMode(.inline)
  }
}

// MARK: - 存储与备份

struct StorageBackupSettingsPage: View {
  @State private var exporting = false
  @State private var importing = false
  @State private var backup: PreferencesFile?
  @State private var restore: SettingsRestore?
  @State private var msg: String?

  var body: some View {
    Form {
      Section("本地存储") {
        NavigationLink { DeferredPage { ArtworkCacheSettings() } } label: {
          SettingsRowLabel(title: "图片缓存", symbol: "photo.stack.fill", color: .pink)
        }.settingAnchor("SettingsView/图片缓存").piliCompactRowInsets()

        NavigationLink { DeferredPage { DataPackPanel() } } label: {
          SettingsRowLabel(title: "本地数据包", symbol: "externaldrive.fill", color: .gray)
        }.settingAnchor("SettingsView/本地数据包").piliCompactRowInsets()
      }

      Section("配置备份与恢复") {
        NavigationLink { DeferredPage { WebBackup() } } label: {
          SettingsRowLabel(title: "WebDAV 备份", symbol: "icloud.fill", color: .blue)
        }.settingAnchor("SettingsView/WebDAV 备份").piliCompactRowInsets()

        Button {
          Task {
            do {
              backup = try await Task.detached(priority: .userInitiated) {
                try PreferencesFile(prefs: .current())
              }.value
              exporting = true
            } catch { msg = error.localizedDescription }
          }
        } label: {
          SettingsRowLabel(title: "导出设置", symbol: "square.and.arrow.up", color: .blue)
        }.settingAnchor("SettingsView/导出设置").piliCompactRowInsets()

        Button { importing = true } label: {
          SettingsRowLabel(title: "从文件恢复", symbol: "square.and.arrow.down", color: .blue)
        }.settingAnchor("SettingsView/从文件恢复").piliCompactRowInsets()
      }
    }
    .formStyle(.grouped)
    .piliCompactSettingsList()
    .navigationTitle("存储与备份")
    .navigationBarTitleDisplayMode(.inline)
    .fileExporter(
      isPresented: $exporting, document: backup, contentType: .json,
      defaultFilename: "PiliNative-settings"
    ) { r in if case .failure(let e) = r { msg = e.localizedDescription } }
    .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
      Task {
        do {
          let u = try result.get()
          restore = try await Task.detached(priority: .userInitiated) {
            let granted = u.startAccessingSecurityScopedResource()
            defer { if granted { u.stopAccessingSecurityScopedResource() } }
            let size = try u.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size <= BackupFormat.limit else { throw ServiceError("文件过大") }
            return try SettingsRestore(Data(contentsOf: u, options: .mappedIfSafe))
          }.value
        } catch { msg = error.localizedDescription }
      }
    }
    .confirmationDialog(
      "覆盖当前设置？", isPresented: Binding(get: { restore != nil }, set: { if !$0 { restore = nil } }),
      presenting: restore
    ) { p in
      Button("恢复") {
        Task {
          do {
            try await Task.detached(priority: .userInitiated) { try p.apply() }.value
            msg = "已恢复设置"
          } catch { msg = error.localizedDescription }
        }
      }
    } message: { p in
      Text(p.summary)
    }
    .alert("备份与恢复", isPresented: Binding(get: { msg != nil }, set: { if !$0 { msg = nil } })) {
      Button("好") {}
    } message: {
      Text(msg ?? "")
    }
  }
}

// MARK: - 网络与支持

struct NetworkSupportSettingsPage: View {
  var body: some View {
    Form {
      Section {
        NavigationLink { DeferredPage { ConnectionSettings() } } label: {
          SettingsRowLabel(title: "网络连接", symbol: "network", color: .blue)
        }.settingAnchor("SettingsView/网络连接").piliCompactRowInsets()

        NavigationLink { DeferredPage { DiagnosticView() } } label: {
          SettingsRowLabel(title: "诊断日志", symbol: "waveform.path.ecg", color: .gray)
        }.settingAnchor("SettingsView/诊断日志").piliCompactRowInsets()

        NavigationLink { DeferredPage { VersionPanel() } } label: {
          SettingsRowLabel(title: "版本与更新", symbol: "arrow.down.app.fill", color: .blue)
        }.settingAnchor("SettingsView/版本与更新").piliCompactRowInsets()
      }
    }
    .formStyle(.grouped)
    .piliCompactSettingsList()
    .navigationTitle("网络与支持")
    .navigationBarTitleDisplayMode(.inline)
  }
}

// MARK: - 关于

struct AboutSettingsPage: View {
  var body: some View {
    Form {
      Section {
        NavigationLink { DeferredPage { AboutPanel() } } label: {
          SettingsRowLabel(title: "关于与数据管理", symbol: "info.circle.fill", color: .gray)
        }.settingAnchor("SettingsView/关于与数据管理").piliCompactRowInsets()

        NavigationLink { DeferredPage { OpenSourceNotices() } } label: {
          SettingsRowLabel(title: "开源许可", symbol: "doc.text.fill", color: .gray)
        }.settingAnchor("SettingsView/开源许可").piliCompactRowInsets()

        Link(destination: UpstreamRelease.lilite) {
          SettingsRowLabel(title: "项目源码", symbol: "chevron.left.forwardslash.chevron.right", color: .gray)
        }.piliCompactRowInsets()
      } footer: {
        Text("轻哩 LiLite").frame(maxWidth: .infinity).padding(.vertical, 6)
      }
    }
    .formStyle(.grouped)
    .piliCompactSettingsList()
    .navigationTitle("关于")
    .navigationBarTitleDisplayMode(.inline)
  }
}
