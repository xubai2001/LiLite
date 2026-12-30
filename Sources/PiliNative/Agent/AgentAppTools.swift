import Foundation

/// App-wide takeover tools for the AI Agent:
/// full 105+ App Settings control with atomic Undo, global navigation, live player control,
/// sleep timer, listen queue, account switching, cache clearing, and expanded Bilibili actions.
extension AgentTools {

  // MARK: - Display Names

  static func appDisplayName(for toolName: String) -> String? {
    switch toolName {
    case "search_app_knowledge": return "检索轻哩知识库"
    case "list_app_settings": return "查看应用设置"
    case "update_app_settings": return "修改应用设置"
    case "reset_app_settings": return "恢复默认设置"
    case "get_app_state": return "读取应用全局状态"
    case "navigate_app": return "切换页面 / 打开内容"
    case "control_player": return "控制实时播放器"
    case "manage_sleep_timer": return "设置定时关闭"
    case "control_listen_queue": return "控制听视频队列"
    case "manage_accounts": return "管理/切换账号"
    case "clear_app_cache": return "清理本地缓存"
    case "get_dynamics_feed": return "查看关注动态"
    case "get_live_rooms": return "浏览推荐直播间"
    case "get_user_relations": return "查看关注/粉丝列表"
    case "coin_video": return "给视频投币"
    case "triple_like_video": return "一键三连"
    case "manage_follow": return "关注/取关/拉黑 UP 主"
    case "post_comment": return "发表视频评论"
    case "send_danmaku": return "发送实时弹幕"
    case "manage_history": return "管理观看历史"
    case "create_favorite_folder": return "新建收藏夹"
    default: return nil
    }
  }

  static let extendedMutationToolNames: Set<String> = [
    "coin_video", "triple_like_video", "manage_follow",
    "post_comment", "send_danmaku", "manage_history", "create_favorite_folder",
  ]

  // MARK: - Schemas

  static func appControlSchemas(hasVideoContext: Bool) -> [AgentToolSchema] {
    var list: [AgentToolSchema] = []
    list.append(contentsOf: settingsAndSystemSchemas())
    list.append(contentsOf: navigationAndMediaSchemas(hasVideoContext: hasVideoContext))
    list.append(contentsOf: extendedBiliSchemas())
    return list
  }

  private static func stringArrayProp(_ description: String) -> AgentJSONValue {
    .object([
      "type": .string("array"),
      "items": .object(["type": .string("string")]),
      "description": .string(description),
    ])
  }

  private static func settingsAndSystemSchemas() -> [AgentToolSchema] {
    let changeItemProps: [String: AgentJSONValue] = [
      "key": prop("string", "设置项 key，如 appearance、appearance.pureBlack、display.force120、play.rate、sponsor.enabled、dm.opacity"),
      "value": .object(["description": .string("新值（布尔、数字或字符串，如 true、1.5、\"dark\"、\"粉红色\"）")]),
    ]
    let changeItemSchema: AgentJSONValue = .object([
      "type": .string("object"),
      "properties": .object(changeItemProps),
      "required": .array([.string("key"), .string("value")]),
    ])
    let changesProp: AgentJSONValue = .object([
      "type": .string("array"),
      "description": .string("要修改的设置项数组，支持一次同时改多项"),
      "items": changeItemSchema,
    ])

    var list: [AgentToolSchema] = []
    list.append(schema(
      name: "search_app_knowledge",
      description: "按需检索内置的轻哩 LiLite 软件知识库（仅返回最相关的 1–3 个章节以节省 token）。回答任何关于轻哩功能、设置页面路径（「设置 › 一级 › 二级」）、哪些设置只能手动改、双内核差异、已知限制或常见问答前，优先调用此工具核实事实，防止幻觉。不传 query 时可查看指定主题的章节目录。",
      properties: [
        "query": prop("string", "检索关键词或短语（如「画中画」「定时关闭」「手动设置」「mpv AVPlayer」「弹幕屏蔽」「空降助手」「离线缓存」「备份」）；留空则返回章节目录"),
        "topic": prop("string", "可选主题过滤：overview(软件概览)、settings-map(设置路径地图)、settings-keys(AI可调key表)、browsing(首页/搜索/番剧/直播)、playback(播放器/画质/字幕/弹幕/手势/定时/听视频/投屏)、interaction(互动/评论/动态/私信)、library-account(历史/收藏/离线/账号/备份)、agent(Agent能力与权限)、faq-limits(只能手动改的设置/已知限制/FAQ)"),
        "max_sections": prop("integer", "可选最多返回章节数，范围 1–5，默认 3"),
      ], required: []))
    list.append(schema(
      name: "list_app_settings",
      description: "查询轻哩 App 所有可配置设置项的精确 key、当前值与允许值（覆盖外观主题、导航动效、120Hz、播放画质倍速、详情手势、空降助手、弹幕样式过滤、推荐/评论/动态过滤、搜索提醒、网络系统共 105+ 项）。修改任何设置前可先用此工具查清 key。",
      properties: [
        "category": prop("string", "可选分类筛选：外观与主题、导航与动效、播放与音画、详情与手势、空降助手、弹幕、内容与过滤、评论与动态、搜索与提醒、网络与系统"),
        "query": prop("string", "可选关键词搜索（中英文均可，如「纯黑」「120Hz」「倍速」「弹幕」「dock」「空降」）"),
        "limit": prop("integer", "可选最大返回条数，默认 50"),
      ], required: []))
    list.append(schema(
      name: "update_app_settings",
      description: "立即批量修改一项或多项轻哩 App 设置（实时生效，且会在对话中生成可一键撤销的变更卡片）。请先确保 key 与 value 符合 list_app_settings 的规范。",
      properties: ["changes": changesProp],
      required: ["changes"]))
    list.append(schema(
      name: "reset_app_settings",
      description: "将指定的一个或多个 App 设置项恢复为出厂默认值（同样支持一键撤销）。",
      properties: ["keys": stringArrayProp("要恢复默认的设置 key 数组")],
      required: ["keys"]))
    list.append(schema(
      name: "get_app_state",
      description: "读取轻哩 App 当前全局运行状态：所在标签页、登录账号列表、当前播放的视频及进度、定时关闭倒计时、听视频队列、图片缓存占用以及常用核心设置快照。",
      properties: [:], required: []))
    list.append(schema(
      name: "manage_accounts",
      description: "查看本机已登录保存的所有 B 站账号，或在已保存账号及游客模式之间直接切换。",
      properties: [
        "action": prop("string", "list(列出所有账号) 或 switch(切换账号)"),
        "target": prop("string", "action=switch 时填写目标账号 UID、昵称关键词，或 guest(切换游客模式)"),
      ], required: ["action"]))
    list.append(schema(
      name: "clear_app_cache",
      description: "清理轻哩本地缓存数据，支持清空搜索历史、清理图片缓存，或全部清理。",
      properties: [
        "scope": prop("string", "search_history(搜索历史)、image_cache(图片缓存) 或 all(两者全部清理)"),
      ], required: ["scope"]))
    return list
  }

  private static func navigationAndMediaSchemas(hasVideoContext: Bool) -> [AgentToolSchema] {
    var list: [AgentToolSchema] = []
    list.append(schema(
      name: "navigate_app",
      description: "接管 App 导航：切换底部主标签页、返回首页、打开指定设置或功能页面，或直接跳转到视频(BV号)/UP主空间(mid)/直播间(room_id)/搜索/排行榜/B站链接。",
      properties: [
        "target": prop("string", "目标页面或动作：home(首页)、dynamics(动态)、mine(我的)、return_home(返回首页)、settings(设置)、appearance_settings(外观设置)、playback_settings(播放设置)、danmaku_settings(弹幕设置)、content_settings(内容浏览设置)、search_notice_settings(搜索提醒设置)、account_privacy_settings(账号隐私设置)、storage_backup_settings(存储备份设置)、network_support_settings(网络支持设置)、about_settings(关于)、agent_settings(Agent设置)、account_management(账号管理)、listen(听视频)、inbox(消息中心)、watch_later(稍后再看)、favorites(收藏夹)、history(历史记录)、downloads(离线缓存)、login(扫码登录)、ranking(全站排行)、live_directory(直播广场)、search(搜索)、video(打开视频)、creator(打开UP主空间)、live_room(打开直播间)、url(打开任意B站链接)"),
        "value": prop("string", "当 target 为 video(BV号)、creator(UP主UID)、live_room(房间号)、search(搜索词)、url(链接) 时填写的目标值"),
      ], required: ["target"]))
    list.append(schema(
      name: "control_player",
      description: hasVideoContext
        ? "实时操控当前视频播放器：播放/暂停/切换、绝对或相对跳转、调整倍速、静音/音量、开关弹幕、查看或切换字幕轨、切换画质、进出全屏、重载视频流、切换分 P。"
        : "若后台/当前有打开的视频播放器，可查询状态并执行播放、暂停、跳转、调倍速、音量、画质、字幕、弹幕、全屏、分 P 等实时控制。",
      properties: [
        "action": prop("string", "操作类型：status(查询状态)、play(播放)、pause(暂停)、toggle(切换播放暂停)、seek(跳到指定秒数)、seek_relative(快进/快退秒数)、set_rate(设倍速)、mute(静音)、unmute(取消静音)、set_volume(设音量0-1或0-100)、toggle_danmaku(开关弹幕)、list_subtitles(列出字幕轨)、select_subtitle(切换或关闭字幕)、switch_quality(切换画质)、fullscreen(进入全屏)、exit_fullscreen(退出全屏)、reload(重新加载流)、switch_part(切换分P)"),
        "value": prop("string", "参数值：seek/seek_relative 填秒数(如 120 或 -15)；set_rate 填倍速(如 1.5)；set_volume 填 0~1 或 0~100；toggle_danmaku 填 true/false；select_subtitle 填字幕名或 off；switch_quality 填画质名或ID(如 4K、1080P、最高、80)；switch_part 填分P序号/标题/next/prev"),
      ], required: ["action"]))
    list.append(schema(
      name: "manage_sleep_timer",
      description: "查询、设置或取消 App 的「定时关闭（睡眠定时）」功能。",
      properties: [
        "action": prop("string", "status(查看状态)、set(设置定时)、cancel(取消定时)"),
        "minutes": prop("integer", "action=set 时的倒计时分钟数（1~1499）"),
        "after_item": prop("boolean", "可选，true 表示倒计时结束后播完当前视频再执行动作，默认 false"),
        "finish_action": prop("string", "可选，到期动作：pause(暂停播放，默认)、home(返回首页)、quit(退出应用)"),
      ], required: ["action"]))
    list.append(schema(
      name: "control_listen_queue",
      description: "全面控制轻哩的「听视频（纯音频后台播放）」队列：查看队列、播放/恢复、暂停、切下一首/上一首、调节听视频倍速、清空并停止，或添加新视频。",
      properties: [
        "action": prop("string", "status(查看队列)、play(播放/恢复)、pause(暂停)、next(下一首)、previous(上一首)、set_speed(设倍速0.5-2.0)、clear(停止并清空队列)、enqueue(加入视频)"),
        "speed": prop("number", "action=set_speed 时的倍速（0.5~2.0）"),
        "bvids": stringArrayProp("action=enqueue 时的视频 BV 号数组"),
      ], required: ["action"]))
    return list
  }

  private static func extendedBiliSchemas() -> [AgentToolSchema] {
    var list: [AgentToolSchema] = []
    list.append(schema(
      name: "get_dynamics_feed",
      description: "读取当前登录账号的关注动态流（或指定 UP 主的空间动态），带视频的动态会附带原生视频卡片。",
      properties: [
        "type": prop("string", "动态分类：all(全部，默认)、video(仅投稿视频)、pgc(番剧)、article(专栏)"),
        "mid": prop("integer", "可选，查看指定 UP 主 UID 的空间动态"),
        "limit": prop("integer", "可选，返回条数，默认 10，最多 20"),
      ], required: []))
    list.append(schema(
      name: "get_live_rooms",
      description: "获取 B 站当前推荐直播间列表，便于挑选并帮用户直接打开直播间。",
      properties: [
        "page": prop("integer", "页码，默认 1"),
        "limit": prop("integer", "返回条数，默认 10，最多 20"),
      ], required: []))
    list.append(schema(
      name: "get_user_relations",
      description: "查看当前登录账号的关注列表或粉丝列表，支持按关键词搜索已关注的 UP 主。",
      properties: [
        "kind": prop("string", "following(我的关注，默认) 或 fans(我的粉丝)"),
        "keyword": prop("string", "可选，在已关注 UP 主中按昵称搜索"),
        "page": prop("integer", "页码，默认 1"),
      ], required: []))
    list.append(schema(
      name: "coin_video",
      description: "给指定视频投 1 或 2 个硬币（可选同时点赞）。投币不可撤销，会按安全模式向用户展示确认。",
      properties: [
        "bvid": prop("string", "目标视频 BV 号（当前视频页可省略）"),
        "count": prop("integer", "投币数量：1 或 2，默认 1"),
        "with_like": prop("boolean", "是否同时点赞，默认 true"),
      ], required: []))
    list.append(schema(
      name: "triple_like_video",
      description: "对指定视频执行「一键三连」（点赞 + 投币 + 收藏）。会按安全模式向用户展示确认。",
      properties: [
        "bvid": prop("string", "目标视频 BV 号（当前视频页可省略）"),
      ], required: []))
    list.append(schema(
      name: "manage_follow",
      description: "关注、取消关注、拉黑或取消拉黑指定 UP 主（支持安全确认与一键撤销）。",
      properties: [
        "mid": prop("integer", "目标 UP 主 UID (mid)"),
        "name": prop("string", "可选，UP 主昵称用于展示确认"),
        "action": prop("string", "follow(关注)、unfollow(取消关注)、block(拉黑)、unblock(取消拉黑)"),
      ], required: ["mid", "action"]))
    list.append(schema(
      name: "post_comment",
      description: "在指定视频评论区发表评论或回复某条评论（发送前会向用户展示完整文案确认）。",
      properties: [
        "bvid": prop("string", "目标视频 BV 号（当前视频页可省略）"),
        "message": prop("string", "要发送的评论正文"),
        "root_rpid": prop("integer", "可选，回复楼中楼时的根评论 ID"),
        "parent_rpid": prop("integer", "可选，回复目标评论 ID"),
      ], required: ["message"]))
    list.append(schema(
      name: "send_danmaku",
      description: "向当前或指定视频发送一条实时弹幕（发送前会向用户展示弹幕文本与时间点确认）。",
      properties: [
        "bvid": prop("string", "可选，视频 BV 号（当前视频页可省略）"),
        "text": prop("string", "弹幕文本内容"),
        "seconds": prop("number", "可选，弹幕出现时间（秒）；默认当前播放进度"),
        "mode": prop("string", "可选，scroll(滚动，默认)、top(顶部)、bottom(底部)"),
      ], required: ["text"]))
    list.append(schema(
      name: "manage_history",
      description: "管理 B 站云端观看历史：暂停记录、恢复记录（可撤销）或删除指定视频的历史记录。",
      properties: [
        "action": prop("string", "pause(暂停记录观看历史)、resume(恢复记录观看历史)、delete(删除指定视频历史)"),
        "bvids": stringArrayProp("action=delete 时要从历史中删除的 BV 号列表"),
      ], required: ["action"]))
    list.append(schema(
      name: "create_favorite_folder",
      description: "为当前账号创建一个新的 B 站收藏夹。",
      properties: [
        "title": prop("string", "新收藏夹名称"),
        "intro": prop("string", "可选，收藏夹简介"),
        "is_private": prop("boolean", "可选，true 为私密收藏夹，默认 false（公开）"),
      ], required: ["title"]))
    return list
  }

  // MARK: - Immediate App-Takeover & Read Tool Execution

  static func executeAppTool(
    call: AgentRawToolCall,
    args: [String: AgentJSONValue],
    videoContext: AgentVideoContext?,
    accountID: String?
  ) async throws -> AgentToolExecutionResult? {
    let ctx = videoContext ?? AgentAppBridge.shared.activeVideoContext
    switch call.name {
    case "search_app_knowledge":
      let query = args["query"]?.stringValue
      let topic = args["topic"]?.stringValue
      let maxSections = args["max_sections"]?.intValue ?? 3
      let result = AgentKnowledgeBase.shared.search(
        query: query,
        topic: topic,
        maxSections: maxSections
      )
      let preview = result.matchCount > 0
        ? "已检索知识库（命中 \(result.matchCount) 节）"
        : "知识库未命中直接章节"
      return AgentToolExecutionResult(output: result.text, preview: preview)

    case "list_app_settings":
      let category = args["category"]?.stringValue
      let query = args["query"]?.stringValue
      let limit = args["limit"]?.intValue ?? 50
      let output = AgentAppSettings.shared.list(category: category, query: query, limit: limit)
      return AgentToolExecutionResult(output: output, preview: "已查询应用设置")

    case "update_app_settings":
      return try runUpdateAppSettings(args: args)

    case "reset_app_settings":
      return try runResetAppSettings(args: args)

    case "get_app_state":
      return await runGetAppState(videoContext: ctx)

    case "navigate_app":
      return try runNavigateApp(args: args)

    case "control_player":
      return try await runControlPlayer(args: args, videoContext: ctx)

    case "manage_sleep_timer":
      return try runManageSleepTimer(args: args)

    case "control_listen_queue":
      return try await runControlListenQueue(args: args)

    case "manage_accounts":
      return try await runManageAccounts(args: args)

    case "clear_app_cache":
      return await runClearAppCache(args: args)

    case "get_dynamics_feed":
      return try await runGetDynamicsFeed(args: args, accountID: accountID)

    case "get_live_rooms":
      return try await runGetLiveRooms(args: args)

    case "get_user_relations":
      return try await runGetUserRelations(args: args, accountID: accountID)

    default:
      return nil
    }
  }

  // MARK: - Settings Tools

  private static func runUpdateAppSettings(args: [String: AgentJSONValue]) throws -> AgentToolExecutionResult {
    var pairs: [(String, AgentJSONValue)] = []
    if let arr = args["changes"]?.arrayValue {
      for item in arr {
        if let k = item["key"]?.stringValue, let v = item["value"] {
          pairs.append((k, v))
        }
      }
    } else if let k = args["key"]?.stringValue, let v = args["value"] {
      pairs.append((k, v))
    }
    guard !pairs.isEmpty else {
      throw ServiceError("请提供 changes 数组（包含 key 和 value）")
    }

    let receipt = AgentAppSettings.shared.applyBatch(pairs)
    var lines: [String] = []
    if !receipt.applied.isEmpty {
      lines.append("已成功修改 \(receipt.applied.count) 项应用设置并实时生效：")
      for item in receipt.applied {
        lines.append("- \(item.title)（\(item.key)）：\(item.oldValue) → \(item.newValue)")
      }
      AppToast.show("已更新 \(receipt.applied.count) 项设置")
    }
    if !receipt.failures.isEmpty {
      lines.append("以下 \(receipt.failures.count) 项未能修改：")
      lines.append(contentsOf: receipt.failures.map { "- \($0)" })
    }
    if receipt.applied.isEmpty && !receipt.failures.isEmpty {
      throw ServiceError(receipt.failures.joined(separator: "；"))
    }
    let card: [AgentRichCard] = receipt.applied.isEmpty
      ? []
      : [.settingsChanged(id: UUID(), receiptID: receipt.id, items: receipt.applied, undone: false)]
    return AgentToolExecutionResult(
      output: lines.joined(separator: "\n"),
      preview: "已修改 \(receipt.applied.count) 项设置",
      cards: card)
  }

  private static func runResetAppSettings(args: [String: AgentJSONValue]) throws -> AgentToolExecutionResult {
    let keys = (args["keys"]?.arrayValue ?? []).compactMap { $0.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
    guard !keys.isEmpty else { throw ServiceError("请提供要重置的设置 key 数组") }

    let receipt = AgentAppSettings.shared.resetKeys(keys)
    var lines: [String] = []
    if !receipt.applied.isEmpty {
      lines.append("已将 \(receipt.applied.count) 项设置恢复为默认值：")
      for item in receipt.applied {
        lines.append("- \(item.title)：\(item.oldValue) → \(item.newValue)")
      }
      AppToast.show("已恢复 \(receipt.applied.count) 项默认设置")
    }
    if !receipt.failures.isEmpty {
      lines.append("失败项：" + receipt.failures.joined(separator: "；"))
    }
    if receipt.applied.isEmpty && !receipt.failures.isEmpty {
      throw ServiceError(receipt.failures.joined(separator: "；"))
    }
    let card: [AgentRichCard] = receipt.applied.isEmpty
      ? []
      : [.settingsChanged(id: UUID(), receiptID: receipt.id, items: receipt.applied, undone: false)]
    return AgentToolExecutionResult(
      output: lines.joined(separator: "\n"),
      preview: "已重置 \(receipt.applied.count) 项设置",
      cards: card)
  }

  // MARK: - App State, Navigation & System Control

  private static func runGetAppState(videoContext: AgentVideoContext?) async -> AgentToolExecutionResult {
    let bridge = AgentAppBridge.shared
    let usage = await ArtworkStore.shared.usage()
    let diskStr = ByteCountFormatter.string(fromByteCount: Int64(usage.disk), countStyle: .file)
    let memStr = ByteCountFormatter.string(fromByteCount: Int64(usage.memory), countStyle: .file)
    let searchHistoryCount = (UserDefaults.standard.array(forKey: "search.history") as? [String])?.count ?? 0

    let sleepText: String
    switch PlaybackSleepTimer.shared.state {
    case .off: sleepText = "未开启"
    case .finishingItem: sleepText = "播完当前视频后停止"
    case .scheduled(let deadline, let afterItem):
      let rem = max(0, Int(deadline.timeIntervalSinceNow.rounded()))
      sleepText = "剩余约 \(rem / 60) 分 \(rem % 60) 秒" + (afterItem ? "（播完当前视频）" : "")
    }

    let q = ListenQueue.shared
    let listenText: String
    if let cur = q.current {
      listenText = "\(q.playing ? "正在播放" : "已暂停")《\(cur.title)》（队列共 \(q.tracks.count) 首，倍速 \(q.speed.formatted())×）"
    } else {
      listenText = q.tracks.isEmpty ? "队列为空" : "待播队列 \(q.tracks.count) 首（未播放）"
    }

    let d = UserDefaults.standard
    let appearance = d.string(forKey: "appearance") ?? "system"
    let pureBlack = d.bool(forKey: "appearance.pureBlack")
    let force120 = d.bool(forKey: HighRefreshRate.key)
    let rate = (d.object(forKey: "play.rate") as? NSNumber)?.doubleValue ?? 1.0
    let sponsor = d.bool(forKey: "sponsor.enabled")
    let dmEnabled = d.object(forKey: "video.danmaku.enabled") as? Bool ?? true
    let nav = NavigationLayout.current()

    var lines: [String] = [
      "当前主标签页：\(bridge.activeTab.title)",
      bridge.accountSummary(),
      "定时关闭：\(sleepText)",
      "听视频：\(listenText)",
      "本地缓存：图片磁盘 \(diskStr) / 内存 \(memStr)，搜索历史 \(searchHistoryCount) 条",
      "核心配置：外观=\(appearance)\(pureBlack ? "(纯黑)" : "") · 120Hz=\(force120 ? "开" : "关") · 底部Dock自动收起=\(nav.collapseBottom ? "开" : "关") · 默认倍速=\(rate.formatted())× · 弹幕=\(dmEnabled ? "开" : "关") · 空降助手=\(sponsor ? "开" : "关")",
    ]
    if let ctx = videoContext {
      lines.append("\n" + ctx.playerStatusSummary())
    } else {
      lines.append("当前播放器：无正在播放的视频页")
    }
    return AgentToolExecutionResult(output: lines.joined(separator: "\n"), preview: "已读取全局状态")
  }

  private static func runNavigateApp(args: [String: AgentJSONValue]) throws -> AgentToolExecutionResult {
    let target = (args["target"]?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    let value = (args["value"]?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    let bridge = AgentAppBridge.shared

    switch target {
    case "home", "首页":
      bridge.switchTab(.home)
      return AgentToolExecutionResult(output: "已切换到「首页」标签页。", preview: "切到首页")
    case "dynamics", "动态":
      bridge.switchTab(.dynamics)
      return AgentToolExecutionResult(output: "已切换到「动态」标签页。", preview: "切到动态")
    case "mine", "profile", "我的":
      bridge.switchTab(.mine)
      return AgentToolExecutionResult(output: "已切换到「我的」标签页。", preview: "切到我的")
    case "return_home", "回到首页":
      bridge.returnHome()
      return AgentToolExecutionResult(output: "已返回首页根页面。", preview: "返回首页")
    case "ranking", "排行榜":
      bridge.openLink(.appPage(.ranking))
      return AgentToolExecutionResult(output: "已打开全站排行榜。", preview: "打开排行榜")
    case "live_directory", "直播广场", "直播":
      bridge.openLink(.appPage(.liveDirectory))
      return AgentToolExecutionResult(output: "已打开直播广场。", preview: "打开直播广场")
    case "search", "搜索":
      bridge.openLink(.search(value))
      return AgentToolExecutionResult(output: value.isEmpty ? "已打开搜索页。" : "已打开搜索「\(value)」。", preview: "打开搜索")
    case "video", "视频":
      guard !value.isEmpty else { throw ServiceError("请提供视频 BV 号或链接") }
      guard let link = SharedLink.parse(value) else { throw ServiceError("无法解析视频地址：\(value)") }
      bridge.openLink(link)
      return AgentToolExecutionResult(output: "已打开视频 \(value)。", preview: "打开视频 \(value)")
    case "creator", "up", "space", "空间":
      guard let mid = Int64(value), mid > 0 else { throw ServiceError("请提供有效的 UP 主 UID (mid)") }
      bridge.openLink(.creator(mid))
      return AgentToolExecutionResult(output: "已打开 UP 主空间（UID \(mid)）。", preview: "打开 UP 空间")
    case "live_room", "room", "直播间":
      guard let roomID = Int64(value), roomID > 0 else { throw ServiceError("请提供有效的直播间号") }
      bridge.openLink(.room(roomID))
      return AgentToolExecutionResult(output: "已打开直播间 \(roomID)。", preview: "打开直播间 \(roomID)")
    case "url", "link":
      guard !value.isEmpty, let link = SharedLink.parse(value) else {
        throw ServiceError("无法识别的 B 站链接或编号：\(value)")
      }
      bridge.openLink(link)
      return AgentToolExecutionResult(output: "已打开链接目标：\(value)。", preview: "已打开目标页")
    default:
      guard let screen = resolveModalScreen(target) else {
        throw ServiceError("未知跳转目标「\(target)」")
      }
      bridge.openScreen(screen)
      return AgentToolExecutionResult(output: "已为你打开「\(screen.title)」。", preview: "打开\(screen.title)")
    }
  }

  private static func resolveModalScreen(_ target: String) -> AgentModalScreen? {
    switch target {
    case "settings", "设置": return .settings
    case "agent_settings", "agent设置": return .agentSettings
    case "appearance_settings", "外观设置": return .appearanceSettings
    case "playback_settings", "播放设置": return .playbackSettings
    case "danmaku_settings", "弹幕设置": return .danmakuSettings
    case "content_settings", "内容设置": return .contentSettings
    case "search_notice_settings", "搜索提醒设置": return .searchNoticeSettings
    case "account_privacy_settings", "账号隐私设置": return .accountPrivacySettings
    case "storage_backup_settings", "存储备份设置": return .storageBackupSettings
    case "network_support_settings", "网络支持设置": return .networkSupportSettings
    case "about_settings", "关于": return .aboutSettings
    case "account_management", "账号管理": return .accountManagement
    case "listen", "听视频": return .listen
    case "inbox", "消息", "消息中心": return .inbox
    case "watch_later", "稍后再看": return .watchLater
    case "favorites", "收藏", "收藏夹": return .favorites
    case "history", "历史", "历史记录": return .history
    case "downloads", "离线", "离线缓存": return .downloads
    case "login", "登录": return .login
    default: return nil
    }
  }

  private static func runControlPlayer(
    args: [String: AgentJSONValue],
    videoContext: AgentVideoContext?
  ) async throws -> AgentToolExecutionResult {
    guard let ctx = videoContext else {
      throw ServiceError("当前没有打开的视频播放器。如需播放某个视频，请先用 navigate_app(target: \"video\", value: \"BV...\") 打开它。")
    }
    let action = (args["action"]?.stringValue ?? "status").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    let rawVal = args["value"]?.stringValue ?? ""

    let msg: String
    switch action {
    case "status", "info":
      msg = ctx.playerStatusSummary()
    case "play", "resume":
      msg = ctx.setPlaying(true)
    case "pause":
      msg = ctx.setPlaying(false)
    case "toggle":
      msg = ctx.togglePlayPause()
    case "seek":
      guard let sec = args["value"]?.doubleValue ?? Double(rawVal), sec.isFinite, sec >= 0 else {
        throw ServiceError("seek 需要提供目标秒数")
      }
      ctx.seekAction(sec)
      msg = "已跳转到 \(clockText(sec))"
    case "seek_relative", "skip":
      guard let delta = args["value"]?.doubleValue ?? Double(rawVal), delta.isFinite else {
        throw ServiceError("seek_relative 需要提供相对秒数（正数快进，负数快退）")
      }
      msg = ctx.seekRelative(delta)
    case "set_rate", "speed":
      guard let r = args["value"]?.doubleValue ?? Double(rawVal) else {
        throw ServiceError("set_rate 需要提供倍速数字（如 1.5）")
      }
      msg = try ctx.setRate(Float(r))
    case "mute":
      msg = ctx.setMuted(true)
    case "unmute":
      msg = ctx.setMuted(false)
    case "set_volume", "volume":
      guard let raw = args["value"]?.doubleValue ?? Double(rawVal) else {
        throw ServiceError("set_volume 需要提供音量值（0~1 或 0~100）")
      }
      let normalized = raw > 1.0 ? min(1.0, raw / 100.0) : max(0.0, raw)
      msg = try ctx.setVolume(Float(normalized))
    case "toggle_danmaku", "danmaku":
      let next: Bool
      if let b = args["value"]?.boolValue {
        next = b
      } else if ["on", "开", "开启", "true", "1"].contains(rawVal.lowercased()) {
        next = true
      } else if ["off", "关", "关闭", "false", "0"].contains(rawVal.lowercased()) {
        next = false
      } else {
        next = !ctx.danmakuVisible
      }
      msg = ctx.setDanmakuVisible(next)
    case "list_subtitles":
      let names = ctx.loadedCaptionNames
      msg = names.isEmpty ? "当前视频暂无可用字幕轨。" : "当前可用字幕轨：" + names.joined(separator: "、")
    case "select_subtitle", "subtitle":
      msg = await ctx.selectSubtitle(query: rawVal)
    case "switch_quality", "quality":
      guard !rawVal.isEmpty else { throw ServiceError("请提供目标画质（如 4K、1080P、最高、最低）") }
      msg = try await ctx.switchQuality(target: rawVal)
    case "fullscreen":
      msg = ctx.setFullscreen(true)
    case "exit_fullscreen":
      msg = ctx.setFullscreen(false)
    case "reload":
      msg = ctx.reloadStream()
    case "switch_part", "part":
      guard !rawVal.isEmpty else { throw ServiceError("请提供分 P 序号、标题、next 或 prev") }
      msg = try ctx.selectPart(rawVal)
    default:
      throw ServiceError("不支持的播放器控制动作：\(action)")
    }
    if action != "status" && action != "list_subtitles" {
      AppToast.show(msg)
    }
    return AgentToolExecutionResult(output: msg, preview: msg)
  }

  private static func runManageSleepTimer(args: [String: AgentJSONValue]) throws -> AgentToolExecutionResult {
    let action = (args["action"]?.stringValue ?? "status").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    let timer = PlaybackSleepTimer.shared
    switch action {
    case "status":
      let text: String
      switch timer.state {
      case .off: text = "定时关闭当前未开启。"
      case .finishingItem: text = "定时关闭已触发，将在当前视频播完后停止。"
      case .scheduled(let d, let after):
        let sec = max(0, Int(d.timeIntervalSinceNow.rounded()))
        text = "定时关闭已开启：剩余 \(sec / 60) 分 \(sec % 60) 秒" + (after ? "（播完当前视频后生效）" : "")
      }
      return AgentToolExecutionResult(output: text, preview: text)
    case "cancel", "off", "stop":
      timer.cancel()
      AppToast.show("已取消定时关闭")
      return AgentToolExecutionResult(output: "已取消定时关闭。", preview: "已取消定时")
    case "set", "start":
      guard let mins = args["minutes"]?.intValue, (1...1499).contains(mins) else {
        throw ServiceError("请提供 1~1499 之间的分钟数")
      }
      let afterItem = args["after_item"]?.boolValue ?? false
      let rawAct = (args["finish_action"]?.stringValue ?? "pause").lowercased()
      let finishAction: PlaybackSleepTimer.FinishAction
      switch rawAct {
      case "home", "返回首页": finishAction = .home
      case "quit", "exit", "退出", "退出应用": finishAction = .quit
      default: finishAction = .pause
      }
      timer.schedule(minutes: mins, afterItem: afterItem, action: finishAction)
      let msg = "已设置 \(mins) 分钟后\(afterItem ? "（播完当前视频）" : "")\(finishAction.rawValue)"
      AppToast.show(msg)
      return AgentToolExecutionResult(output: msg, preview: msg)
    default:
      throw ServiceError("action 须为 status、set 或 cancel")
    }
  }

  private static func runControlListenQueue(args: [String: AgentJSONValue]) async throws -> AgentToolExecutionResult {
    let action = (args["action"]?.stringValue ?? "status").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    let q = ListenQueue.shared
    switch action {
    case "status":
      var lines: [String] = []
      if let cur = q.current {
        lines.append("当前播放：\(cur.title)（\(q.playing ? "播放中" : "已暂停")，\(clockText(q.clock))/\(clockText(q.duration))，倍速 \(q.speed.formatted())×）")
      } else {
        lines.append("当前无正在播放的听视频曲目。")
      }
      lines.append("队列总数：\(q.tracks.count) 首")
      for (i, t) in q.tracks.prefix(10).enumerated() {
        let mark = t.id == q.current?.id ? "▶ " : ""
        lines.append("\(i + 1). \(mark)\(t.title)（\(t.bvid)）")
      }
      return AgentToolExecutionResult(output: lines.joined(separator: "\n"), preview: "队列共 \(q.tracks.count) 首")
    case "play", "resume":
      if q.current != nil {
        q.resume()
        return AgentToolExecutionResult(output: "已恢复听视频播放。", preview: "已恢复听视频")
      } else if let first = q.tracks.first {
        q.start(first)
        return AgentToolExecutionResult(output: "已开始播放队列首曲：\(first.title)", preview: "开始听视频")
      } else {
        throw ServiceError("听视频队列为空，请先加入视频")
      }
    case "pause":
      q.pause()
      return AgentToolExecutionResult(output: "已暂停听视频播放。", preview: "已暂停听视频")
    case "next":
      q.step(1)
      return AgentToolExecutionResult(output: "已切换到听视频下一首。", preview: "切下一首")
    case "previous", "prev":
      q.step(-1)
      return AgentToolExecutionResult(output: "已切换到听视频上一首。", preview: "切上一首")
    case "set_speed", "speed":
      guard let s = args["speed"]?.doubleValue, (0.5...2.0).contains(s) else {
        throw ServiceError("听视频倍速须在 0.5 到 2.0 之间")
      }
      q.setSpeed(s)
      return AgentToolExecutionResult(output: "已将听视频倍速设为 \(q.speed.formatted())×。", preview: "倍速 \(q.speed.formatted())×")
    case "clear", "stop":
      q.stop()
      if !q.tracks.isEmpty {
        q.remove(IndexSet(integersIn: q.tracks.indices))
      }
      return AgentToolExecutionResult(output: "已停止并清空听视频队列。", preview: "已清空队列")
    case "enqueue":
      let bvids = (args["bvids"]?.arrayValue ?? []).compactMap { $0.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }
      guard !bvids.isEmpty else { throw ServiceError("请提供要加入的 BV 号数组") }
      var added: [String] = []
      for bv in bvids.prefix(10) {
        if let detail = try? await BiliAPI.shared.detail(bv),
           let cid = detail.cid ?? detail.pages?.first?.cid {
          q.add(ListenTrack(detail, cid: cid))
          added.append(detail.title)
        }
      }
      guard !added.isEmpty else { throw ServiceError("未能读取视频信息以加入队列") }
      return AgentToolExecutionResult(
        output: "已加入听视频队列（\(added.count) 首）：" + added.joined(separator: "、"),
        preview: "已加 \(added.count) 首")
    default:
      throw ServiceError("不支持的听视频操作：\(action)")
    }
  }

  private static func runManageAccounts(args: [String: AgentJSONValue]) async throws -> AgentToolExecutionResult {
    let action = (args["action"]?.stringValue ?? "list").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    switch action {
    case "list":
      let text = AgentAppBridge.shared.accountSummary()
      return AgentToolExecutionResult(output: text, preview: "已读取账号列表")
    case "switch":
      let target = args["target"]?.stringValue ?? ""
      let msg = try await AgentAppBridge.shared.switchAccount(target: target)
      AppToast.show(msg)
      return AgentToolExecutionResult(output: msg, preview: msg)
    default:
      throw ServiceError("action 须为 list 或 switch")
    }
  }

  private static func runClearAppCache(args: [String: AgentJSONValue]) async -> AgentToolExecutionResult {
    let scope = (args["scope"]?.stringValue ?? "all").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    var done: [String] = []
    if scope == "search_history" || scope == "all" {
      UserDefaults.standard.removeObject(forKey: "search.history")
      done.append("已清空本地搜索历史")
    }
    if scope == "image_cache" || scope == "all" {
      let before = await ArtworkStore.shared.usage()
      let freed = ByteCountFormatter.string(fromByteCount: Int64(before.disk + before.memory), countStyle: .file)
      await ArtworkStore.shared.clear()
      done.append("已清理图片缓存（释放约 \(freed)）")
    }
    let msg = done.isEmpty ? "未识别的清理范围，可选：search_history、image_cache、all" : done.joined(separator: "；")
    if !done.isEmpty { AppToast.show(msg) }
    return AgentToolExecutionResult(output: msg, preview: msg)
  }

  // MARK: - Expanded Bilibili Read Tools

  private static func runGetDynamicsFeed(
    args: [String: AgentJSONValue],
    accountID: String?
  ) async throws -> AgentToolExecutionResult {
    let feedType = args["type"]?.stringValue ?? "all"
    let mid = args["mid"]?.int64Value
    let limit = min(20, max(1, args["limit"]?.intValue ?? 10))
    if mid == nil && (accountID == nil || accountID?.isEmpty == true) {
      throw ServiceError("查看关注动态流需要先登录 B 站账号；也可指定具体 UP 主的 mid 查看其空间动态")
    }
    let page = try await BiliAPI.shared.dynamics(
      offset: nil, author: mid, videoOnly: feedType == "video",
      feedType: mid == nil ? feedType : nil, user: accountID)
    let items = Array(page.items.prefix(limit))
    if items.isEmpty {
      return AgentToolExecutionResult(output: "暂无更多动态内容。", preview: "无动态")
    }
    var lines: [String] = ["动态列表（共 \(items.count) 条）："]
    var videoCards: [AgentVideoCard] = []
    for (i, entry) in items.enumerated() {
      let bodyPreview = entry.body.trimmingCharacters(in: .whitespacesAndNewlines)
        .replacingOccurrences(of: "\n", with: " ").prefix(100)
      var line = "\(i + 1). [\(entry.author)] \(entry.date)"
      if !bodyPreview.isEmpty { line += " · \(bodyPreview)" }
      if let card = entry.card {
        line += " | 附带视频：《\(card.title)》"
        if let v = card.preview {
          line += "（\(v.bvid)）"
          videoCards.append(AgentVideoCard(
            bvid: v.bvid, aid: v.aid, title: v.title, cover: v.pic,
            author: entry.author, duration: v.duration, views: nil, danmaku: nil, note: entry.date))
        }
      }
      lines.append(line)
    }
    let richCards: [AgentRichCard] = videoCards.isEmpty
      ? []
      : [.videos(id: UUID(), title: "动态中的视频", items: Array(videoCards.prefix(8)))]
    return AgentToolExecutionResult(
      output: lines.joined(separator: "\n"),
      preview: "读取 \(items.count) 条动态",
      cards: richCards)
  }

  private static func runGetLiveRooms(args: [String: AgentJSONValue]) async throws -> AgentToolExecutionResult {
    let pageNum = max(1, args["page"]?.intValue ?? 1)
    let limit = min(20, max(1, args["limit"]?.intValue ?? 10))
    let page = try await BiliAPI.shared.rooms(area: nil, child: nil, page: pageNum)
    let rooms = Array(page.items.prefix(limit))
    if rooms.isEmpty {
      return AgentToolExecutionResult(output: "暂时没有推荐的直播间。", preview: "无直播间")
    }
    var lines: [String] = ["推荐直播间（第 \(pageNum) 页，共 \(rooms.count) 个）："]
    for (i, room) in rooms.enumerated() {
      lines.append("\(i + 1). \(room.title) · 主播：\(room.uname ?? "未知") · 房间号：\(room.roomid)")
    }
    return AgentToolExecutionResult(output: lines.joined(separator: "\n"), preview: "获取 \(rooms.count) 个直播间")
  }

  private static func runGetUserRelations(
    args: [String: AgentJSONValue],
    accountID: String?
  ) async throws -> AgentToolExecutionResult {
    guard let uid = accountID, !uid.isEmpty else {
      throw ServiceError("查看关注或粉丝列表需要先登录 B 站账号")
    }
    let kind = (args["kind"]?.stringValue ?? "following").lowercased()
    let isFans = kind == "fans" || kind == "followers" || kind == "粉丝"
    let keyword = args["keyword"]?.stringValue ?? ""
    let pageNum = max(1, args["page"]?.intValue ?? 1)
    let page = try await BiliAPI.shared.connections(
      uid: uid, fans: isFans, page: pageNum, term: keyword, expectedAccount: uid)
    if page.items.isEmpty {
      return AgentToolExecutionResult(
        output: keyword.isEmpty ? (isFans ? "粉丝列表为空。" : "关注列表为空。") : "未找到昵称包含「\(keyword)」的已关注 UP 主。",
        preview: "无结果")
    }
    let header = isFans ? "我的粉丝" : (keyword.isEmpty ? "我的关注" : "关注搜索「\(keyword)」")
    var lines: [String] = ["\(header)（第 \(pageNum) 页，共 \(page.items.count) 位）："]
    for (i, person) in page.items.enumerated() {
      let sign = (person.sign ?? "").replacingOccurrences(of: "\n", with: " ").prefix(40)
      lines.append("\(i + 1). \(person.uname ?? "UID \(person.mid)")（UID \(person.mid)）" + (sign.isEmpty ? "" : " · \(sign)"))
    }
    return AgentToolExecutionResult(output: lines.joined(separator: "\n"), preview: "\(page.items.count) 位用户")
  }

  // MARK: - Expanded Guarded Bilibili Write Actions

  static func buildExtendedMutationPlan(
    call: AgentRawToolCall,
    args: [String: AgentJSONValue],
    videoContext: AgentVideoContext?
  ) throws -> MutationPlan? {
    let ctx = videoContext ?? AgentAppBridge.shared.activeVideoContext
    let encoder = JSONEncoder()

    switch call.name {
    case "coin_video":
      let bvid = (args["bvid"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines))
        .flatMap { $0.isEmpty ? nil : $0 } ?? ctx?.video.bvid
      guard let bvid, ArchiveNumber.av(bvid) != nil else { throw ServiceError("未提供有效的视频 BV 号") }
      let count = (args["count"]?.intValue ?? 1) == 2 ? 2 : 1
      let withLike = args["with_like"]?.boolValue ?? true
      let normalized: AgentJSONValue = .object([
        "bvid": .string(bvid), "count": .number(Double(count)), "with_like": .bool(withLike),
      ])
      let data = try encoder.encode(normalized)
      return MutationPlan(
        title: "给视频投 \(count) 个硬币",
        summary: "\(bvid)" + (withLike ? "（同时点赞）" : ""),
        previewItems: ["投币：\(count) 枚（不可撤销）", "视频：\(bvid)"],
        normalizedArgsJSON: String(decoding: data, as: UTF8.self),
        isLowRiskReversible: false,
        undoable: false)

    case "triple_like_video":
      let bvid = (args["bvid"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines))
        .flatMap { $0.isEmpty ? nil : $0 } ?? ctx?.video.bvid
      guard let bvid, ArchiveNumber.av(bvid) != nil else { throw ServiceError("未提供有效的视频 BV 号") }
      let normalized: AgentJSONValue = .object(["bvid": .string(bvid)])
      let data = try encoder.encode(normalized)
      return MutationPlan(
        title: "一键三连（点赞+投币+收藏）",
        summary: "目标视频：\(bvid)",
        previewItems: ["将消耗 2 枚硬币（不可撤销）", "目标：\(bvid)"],
        normalizedArgsJSON: String(decoding: data, as: UTF8.self),
        isLowRiskReversible: false,
        undoable: false)

    case "manage_follow":
      guard let mid = args["mid"]?.int64Value, mid > 0 else { throw ServiceError("请提供有效的 UP 主 UID (mid)") }
      let action = (args["action"]?.stringValue ?? "follow").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
      guard ["follow", "unfollow", "block", "unblock"].contains(action) else {
        throw ServiceError("action 须为 follow、unfollow、block 或 unblock")
      }
      let name = args["name"]?.stringValue ?? "UID \(mid)"
      let normalized: AgentJSONValue = .object([
        "mid": .number(Double(mid)), "action": .string(action), "name": .string(name),
      ])
      let data = try encoder.encode(normalized)
      let verb: String
      switch action {
      case "follow": verb = "关注"
      case "unfollow": verb = "取消关注"
      case "block": verb = "拉黑"
      default: verb = "取消拉黑"
      }
      return MutationPlan(
        title: "\(verb) \(name)",
        summary: "UID \(mid)",
        previewItems: ["\(verb)：\(name)（UID \(mid)）"],
        normalizedArgsJSON: String(decoding: data, as: UTF8.self),
        isLowRiskReversible: action == "follow",
        undoable: true)

    case "post_comment":
      let bvid = (args["bvid"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines))
        .flatMap { $0.isEmpty ? nil : $0 } ?? ctx?.video.bvid
      guard let bvid, ArchiveNumber.av(bvid) != nil else { throw ServiceError("未提供有效的视频 BV 号") }
      let message = (args["message"]?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
      guard !message.isEmpty else { throw ServiceError("评论内容不能为空") }
      var obj: [String: AgentJSONValue] = ["bvid": .string(bvid), "message": .string(message)]
      if let root = args["root_rpid"]?.int64Value, root > 0 { obj["root_rpid"] = .number(Double(root)) }
      if let parent = args["parent_rpid"]?.int64Value, parent > 0 { obj["parent_rpid"] = .number(Double(parent)) }
      let data = try encoder.encode(AgentJSONValue.object(obj))
      return MutationPlan(
        title: "发表视频评论",
        summary: "目标视频：\(bvid)",
        previewItems: [String(message.prefix(120))],
        normalizedArgsJSON: String(decoding: data, as: UTF8.self),
        isLowRiskReversible: false,
        undoable: false)

    case "send_danmaku":
      let bvid = (args["bvid"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines))
        .flatMap { $0.isEmpty ? nil : $0 } ?? ctx?.video.bvid
      guard let bvid, ArchiveNumber.av(bvid) != nil else { throw ServiceError("未提供有效的视频 BV 号") }
      let text = (args["text"]?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
      guard !text.isEmpty else { throw ServiceError("弹幕内容不能为空") }
      let sec = max(0, args["seconds"]?.doubleValue ?? ctx?.currentSeconds ?? 0)
      let modeStr = (args["mode"]?.stringValue ?? "scroll").lowercased()
      let mode = modeStr == "top" ? 5 : modeStr == "bottom" ? 4 : 1
      var obj: [String: AgentJSONValue] = [
        "bvid": .string(bvid), "text": .string(text),
        "seconds": .number(sec), "mode": .number(Double(mode)),
      ]
      if let cid = ctx?.cid, ctx?.video.bvid == bvid {
        obj["cid"] = .number(Double(cid))
      }
      let data = try encoder.encode(AgentJSONValue.object(obj))
      return MutationPlan(
        title: "发送视频弹幕",
        summary: "\(bvid) · 时间点 \(clockText(sec))",
        previewItems: ["「\(text)」@ \(clockText(sec))"],
        normalizedArgsJSON: String(decoding: data, as: UTF8.self),
        isLowRiskReversible: false,
        undoable: false)

    case "manage_history":
      let action = (args["action"]?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
      if action == "pause" || action == "resume" {
        let normalized: AgentJSONValue = .object(["action": .string(action)])
        let data = try encoder.encode(normalized)
        let title = action == "pause" ? "暂停记录观看历史" : "恢复记录观看历史"
        return MutationPlan(
          title: title,
          summary: "同步修改 B 站云端历史记录开关",
          previewItems: [title],
          normalizedArgsJSON: String(decoding: data, as: UTF8.self),
          isLowRiskReversible: true,
          undoable: true)
      } else if action == "delete" {
        let bvids = (args["bvids"]?.arrayValue ?? [])
          .compactMap { $0.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) }
          .filter { ArchiveNumber.av($0) != nil }
        guard !bvids.isEmpty else { throw ServiceError("请提供要删除的 BV 号列表") }
        let normalized: AgentJSONValue = .object([
          "action": .string("delete"), "bvids": .array(bvids.map { .string($0) }),
        ])
        let data = try encoder.encode(normalized)
        return MutationPlan(
          title: "删除观看历史（\(bvids.count) 条）",
          summary: "从 B 站云端观看历史中移除以下视频",
          previewItems: bvids,
          normalizedArgsJSON: String(decoding: data, as: UTF8.self),
          isLowRiskReversible: false,
          undoable: false)
      }
      throw ServiceError("action 须为 pause、resume 或 delete")

    case "create_favorite_folder":
      let title = (args["title"]?.stringValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
      guard !title.isEmpty else { throw ServiceError("收藏夹名称不能为空") }
      let intro = args["intro"]?.stringValue ?? ""
      let isPrivate = args["is_private"]?.boolValue ?? false
      let normalized: AgentJSONValue = .object([
        "title": .string(title), "intro": .string(intro), "is_private": .bool(isPrivate),
      ])
      let data = try encoder.encode(normalized)
      return MutationPlan(
        title: "新建收藏夹「\(title)」",
        summary: (isPrivate ? "私密" : "公开") + (intro.isEmpty ? "" : " · \(intro)"),
        previewItems: ["名称：\(title)", "可见性：\(isPrivate ? "私密" : "公开")"],
        normalizedArgsJSON: String(decoding: data, as: UTF8.self),
        isLowRiskReversible: false,
        undoable: false)

    default:
      return nil
    }
  }

  static func performExtendedMutation(
    toolName: String,
    args: [String: AgentJSONValue],
    accountID uid: String,
    undo: Bool
  ) async throws -> String? {
    switch toolName {
    case "coin_video":
      guard let bvid = args["bvid"]?.stringValue, let aid = ArchiveNumber.av(bvid) else {
        throw ServiceError("视频 BV 号无效")
      }
      let count = (args["count"]?.intValue ?? 1) == 2 ? 2 : 1
      let withLike = args["with_like"]?.boolValue ?? true
      try await BiliAPI.shared.submit(
        "/x/web-interface/coin/add",
        ["aid": String(aid), "multiply": String(count), "select_like": withLike ? "1" : "0"],
        expectedAccount: uid)
      return "已为 \(bvid) 投币 \(count) 枚" + (withLike ? "并点赞" : "")

    case "triple_like_video":
      guard let bvid = args["bvid"]?.stringValue, let aid = ArchiveNumber.av(bvid) else {
        throw ServiceError("视频 BV 号无效")
      }
      try await BiliAPI.shared.submit(
        "/x/web-interface/archive/like/triple", ["aid": String(aid)], expectedAccount: uid)
      return "已对 \(bvid) 完成一键三连"

    case "manage_follow":
      guard let mid = args["mid"]?.int64Value, mid > 0 else { throw ServiceError("UID 无效") }
      let raw = (args["action"]?.stringValue ?? "follow").lowercased()
      let name = args["name"]?.stringValue ?? "UID \(mid)"
      let effective: String
      if undo {
        switch raw {
        case "follow": effective = "unfollow"
        case "unfollow": effective = "follow"
        case "block": effective = "unblock"
        default: effective = "block"
        }
      } else {
        effective = raw
      }
      let actCode: String
      let desc: String
      switch effective {
      case "follow": actCode = "1"; desc = "关注"
      case "unfollow": actCode = "2"; desc = "取消关注"
      case "block": actCode = "5"; desc = "拉黑"
      default: actCode = "6"; desc = "取消拉黑"
      }
      try await BiliAPI.shared.submit(
        "/x/relation/modify", ["fid": String(mid), "act": actCode, "re_src": "11"], expectedAccount: uid)
      return undo ? "已撤销：\(desc) \(name)" : "已\(desc) \(name)"

    case "post_comment":
      guard let bvid = args["bvid"]?.stringValue, let aid = ArchiveNumber.av(bvid),
            let message = args["message"]?.stringValue, !message.isEmpty
      else { throw ServiceError("评论参数无效") }
      var fields = ["oid": String(aid), "type": "1", "message": message]
      if let root = args["root_rpid"]?.int64Value, root > 0 {
        fields["root"] = String(root)
        fields["parent"] = String(args["parent_rpid"]?.int64Value ?? root)
      }
      _ = try await BiliAPI.shared.submitResponse("/x/v2/reply/add", fields, expectedAccount: uid)
      return "已在 \(bvid) 评论区发表评论"

    case "send_danmaku":
      guard let bvid = args["bvid"]?.stringValue, let text = args["text"]?.stringValue, !text.isEmpty else {
        throw ServiceError("弹幕参数无效")
      }
      var resolvedCID = args["cid"]?.int64Value
      if resolvedCID == nil {
        let detail = try await BiliAPI.shared.detail(bvid)
        resolvedCID = detail.cid ?? detail.pages?.first?.cid
      }
      guard let cid = resolvedCID, cid > 0 else { throw ServiceError("未能获取视频分 P 的 cid") }
      let sec = max(0, args["seconds"]?.doubleValue ?? 0)
      let mode = args["mode"]?.intValue ?? 1
      let fields = [
        "type": "1", "oid": String(cid), "bvid": bvid, "msg": text,
        "progress": String(Int64(sec * 1000)), "mode": String(mode), "color": "16777215",
        "fontsize": "25", "pool": "0",
        "rnd": String(Int64(Date().timeIntervalSince1970 * 1_000_000)),
      ]
      _ = try await BiliAPI.shared.submitResponse("/x/v2/dm/post", fields, expectedAccount: uid)
      return "已在 \(clockText(sec)) 发送弹幕「\(text)」"

    case "manage_history":
      let raw = (args["action"]?.stringValue ?? "").lowercased()
      if raw == "pause" || raw == "resume" {
        let shouldPause = undo ? (raw != "pause") : (raw == "pause")
        try await BiliAPI.shared.submit(
          "/x/v2/history/shadow/set",
          ["switch": shouldPause ? "true" : "false", "jsonp": "jsonp"],
          expectedAccount: uid)
        if undo {
          return shouldPause ? "已撤销：恢复暂停历史记录" : "已撤销：重新开启历史记录"
        }
        return shouldPause ? "已暂停记录观看历史" : "已恢复记录观看历史"
      } else if raw == "delete" {
        let bvids = (args["bvids"]?.arrayValue ?? []).compactMap(\.stringValue)
        let kids = bvids.compactMap(ArchiveNumber.av).map { "archive_\($0)" }
        guard !kids.isEmpty else { throw ServiceError("无法解析视频 AV 号") }
        try await BiliAPI.shared.submit(
          "/x/v2/history/delete",
          ["kid": kids.joined(separator: ","), "jsonp": "jsonp"],
          expectedAccount: uid)
        return "已从观看历史删除 \(kids.count) 个视频"
      }
      throw ServiceError("不支持的历史操作：\(raw)")

    case "create_favorite_folder":
      guard let title = args["title"]?.stringValue, !title.isEmpty else {
        throw ServiceError("收藏夹名称无效")
      }
      let intro = args["intro"]?.stringValue ?? ""
      let isPrivate = args["is_private"]?.boolValue ?? false
      try await BiliAPI.shared.submit(
        "/x/v3/fav/folder/add",
        ["title": title, "intro": intro, "privacy": isPrivate ? "1" : "0", "cover": ""],
        expectedAccount: uid)
      return "已新建收藏夹「\(title)」"

    default:
      return nil
    }
  }
}
