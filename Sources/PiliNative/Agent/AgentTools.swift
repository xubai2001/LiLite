import Foundation

struct AgentToolExecutionResult: Sendable {
  let output: String
  let preview: String
  var cards: [AgentRichCard] = []
  var pendingAction: AgentPendingAction? = nil
}

/// Complete Bilibili + Player tool suite for the AI Agent, with Dry-Run preview and Undo support for write actions.
@MainActor enum AgentTools {

  // MARK: - Tool Display Metadata

  static func displayName(for toolName: String) -> String {
    if let appName = appDisplayName(for: toolName) { return appName }
    switch toolName {
    case "get_current_video_context": return "读取当前视频状态"
    case "get_video_detail": return "读取视频详情与总结"
    case "get_video_subtitles": return "读取视频字幕"
    case "get_video_comments": return "读取热门评论"
    case "get_video_danmaku": return "读取视频弹幕"
    case "search_videos": return "搜索 B 站视频"
    case "get_up_videos": return "查看 UP 主投稿"
    case "get_popular_videos": return "查看全站热门"
    case "get_watch_later": return "查看稍后再看"
    case "get_watch_history": return "查看观看历史"
    case "get_favorite_folders": return "查看收藏夹"
    case "seek_player": return "跳转播放进度"
    case "mark_skip_segments": return "标记跳过/高能片段"
    case "enqueue_listen": return "加入听视频队列"
    case "manage_watch_later": return "管理稍后再看"
    case "like_video": return "点赞/取消点赞"
    case "manage_favorite": return "管理视频收藏"
    default: return toolName
    }
  }

  static func summarizeArguments(_ raw: String) -> String {
    let args = AgentJSONValue.parseObject(from: raw)
    guard !args.isEmpty else { return "" }
    if let changes = args["changes"]?.arrayValue, !changes.isEmpty {
      let keys = changes.prefix(3).compactMap { $0["key"]?.stringValue }
      let suffix = changes.count > 3 ? " 等 \(changes.count) 项" : ""
      return keys.joined(separator: ", ") + suffix
    }
    let priorityKeys = ["target", "action", "category", "keyword", "query", "value", "bvid", "mode", "seconds", "minutes", "mid", "folder_id", "scope", "title"]
    var parts: [String] = []
    for key in priorityKeys {
      if let val = args[key]?.stringValue, !val.isEmpty {
        parts.append("\(key): \(val.prefix(24))")
      }
    }
    if parts.isEmpty {
      for (k, v) in args.sorted(by: { $0.key < $1.key }).prefix(2) {
        if let s = v.stringValue, !s.isEmpty { parts.append("\(k): \(s.prefix(20))") }
      }
    }
    return parts.joined(separator: " · ")
  }

  // MARK: - Schemas

  static func schemas(hasVideoContext: Bool) -> [AgentToolSchema] {
    var list: [AgentToolSchema] = appControlSchemas(hasVideoContext: hasVideoContext)

    if hasVideoContext {
      list.append(schema(
        name: "get_current_video_context",
        description: "获取用户当前正在观看的视频详情、分 P、简介、播放进度（秒）、时长以及已有字幕/弹幕概览。",
        properties: [:], required: []))

      list.append(schema(
        name: "get_video_danmaku",
        description: "读取当前视频的弹幕。可指定某时间点前后，或不指定以获取高权重代表性弹幕。",
        properties: [
          "around_seconds": prop("number", "可选，目标时间点（秒）；不填则按权重全片采样"),
          "window_seconds": prop("number", "可选，前后窗口半径（秒），默认 30"),
          "limit": prop("integer", "可选，最多条数，默认 45"),
        ], required: []))

      list.append(schema(
        name: "seek_player",
        description: "把当前正在播放的视频跳转到指定时间（秒），可用于“跳到结论处/跳过广告”。",
        properties: [
          "seconds": prop("number", "目标跳转时间（秒）"),
          "label": prop("string", "可选，这段时间的简短标签说明"),
        ], required: ["seconds"]))

      list.append(schema(
        name: "mark_skip_segments",
        description: "在当前播放器进度条上标记识别出的赞助/恰饭广告、片头、片尾或精彩时刻片段，支持自动跳过或高亮。",
        properties: [
          "segments": .object([
            "type": .string("array"),
            "description": .string("片段数组"),
            "items": .object([
              "type": .string("object"),
              "properties": .object([
                "start": prop("number", "开始时间（秒）"),
                "end": prop("number", "结束时间（秒），需大于 start"),
                "category": prop("string", "类型：sponsor(赞助恰饭)、selfpromo(推广)、intro(片头)、outro(片尾)、interaction(三连提醒)、poi_highlight(精彩时刻)"),
                "label": prop("string", "简短中文说明，如「商单广告」"),
              ]),
              "required": .array([.string("start"), .string("end"), .string("category")]),
            ]),
          ]),
        ], required: ["segments"]))
    }

    list.append(schema(
      name: "get_video_detail",
      description: "获取指定 BV 号视频的完整信息（标题、UP主、播放/点赞/投币/收藏/评论数、简介、分P）以及 B 站官方 AI 总结（若有）。",
      properties: [
        "bvid": prop("string", "视频 BV 号（如 BV1xx411c7mD）；当前视频页可省略"),
      ], required: []))

    list.append(schema(
      name: "get_video_subtitles",
      description: "读取视频带时间戳的字幕。支持全片采样(summary)、当前时间附近(around)、关键词搜索(search)或指定区间(range)。",
      properties: [
        "bvid": prop("string", "可选，目标 BV 号；在视频页内省略时默认读取当前视频"),
        "mode": prop("string", "读取模式：summary（默认，全片均匀采样）、around（某秒附近）、range（start~end区间）、search（搜关键词）"),
        "around_seconds": prop("number", "mode=around 时的中心秒数（默认当前播放位置）"),
        "window_seconds": prop("number", "mode=around 时的前后窗口半径（秒），默认 60"),
        "start_seconds": prop("number", "mode=range 时的起始秒数"),
        "end_seconds": prop("number", "mode=range 时的结束秒数"),
        "query": prop("string", "mode=search 时的搜索关键词"),
      ], required: []))

    list.append(schema(
      name: "get_video_comments",
      description: "读取视频评论（按热度或时间排序），包含置顶评论、点赞数和回复数，用于总结评论区风向或查找高赞补充信息。",
      properties: [
        "bvid": prop("string", "可选，视频 BV 号；视频页内可省略"),
        "sort": prop("string", "排序：hot（按热度，默认）或 time（按时间）"),
        "limit": prop("integer", "返回条数，默认 20，最多 30"),
      ], required: []))

    list.append(schema(
      name: "search_videos",
      description: "在 B 站搜索视频，结果会以原生视频卡片形式呈现给用户。",
      properties: [
        "keyword": prop("string", "搜索关键词"),
        "order": prop("string", "排序：totalrank（综合，默认）、click（最多播放）、pubdate（最新发布）、dm（最多弹幕）、stow（最多收藏）"),
        "page": prop("integer", "页码，默认 1"),
        "limit": prop("integer", "返回条数，默认 8，最多 12"),
      ], required: ["keyword"]))

    list.append(schema(
      name: "get_up_videos",
      description: "查看指定 UP 主（mid）的最新投稿视频，支持关键词筛选。",
      properties: [
        "mid": prop("integer", "UP 主的 UID (mid)"),
        "keyword": prop("string", "可选，稿件标题筛选词"),
        "page": prop("integer", "页码，默认 1"),
        "limit": prop("integer", "返回条数，默认 8"),
      ], required: ["mid"]))

    list.append(schema(
      name: "get_popular_videos",
      description: "获取 B 站当前全站热门视频列表。",
      properties: [
        "page": prop("integer", "页码，默认 1"),
        "limit": prop("integer", "返回条数，默认 8"),
      ], required: []))

    list.append(schema(
      name: "get_watch_later",
      description: "读取当前登录账号的「稍后再看」列表，支持关键词筛选。",
      properties: [
        "keyword": prop("string", "可选，标题筛选词"),
        "page": prop("integer", "页码，默认 1"),
        "limit": prop("integer", "返回条数，默认 15"),
      ], required: []))

    list.append(schema(
      name: "get_watch_history",
      description: "读取当前登录账号的最近「观看历史」，支持关键词搜索。",
      properties: [
        "keyword": prop("string", "可选，历史搜索关键词"),
        "limit": prop("integer", "返回条数，默认 15"),
      ], required: []))

    list.append(schema(
      name: "get_favorite_folders",
      description: "列出当前账号创建的收藏夹；若提供 folder_id，则读取该收藏夹内的视频列表。",
      properties: [
        "folder_id": prop("integer", "可选，指定收藏夹 ID 以读取其内容；省略时列出所有收藏夹"),
        "keyword": prop("string", "可选，收藏夹内搜索词"),
        "page": prop("integer", "页码，默认 1"),
      ], required: []))

    list.append(schema(
      name: "enqueue_listen",
      description: "把一个或多个视频（BV 号）加入轻哩的「听视频」待播队列。",
      properties: [
        "bvids": .object([
          "type": .string("array"),
          "items": .object(["type": .string("string")]),
          "description": .string("要加入听视频队列的 BV 号列表"),
        ]),
      ], required: ["bvids"]))

    list.append(schema(
      name: "manage_watch_later",
      description: "批量将视频加入或移出当前账号的「稍后再看」列表（安全/自动模式下删除或批量修改会先向用户展示预览确认）。",
      properties: [
        "action": prop("string", "add（加入）或 remove（移出）"),
        "bvids": .object([
          "type": .string("array"),
          "items": .object(["type": .string("string")]),
          "description": .string("目标视频 BV 号数组"),
        ]),
        "reason": prop("string", "可选，给用户展示的操作原因说明"),
      ], required: ["action", "bvids"]))

    list.append(schema(
      name: "like_video",
      description: "给指定视频点赞或取消点赞。",
      properties: [
        "bvid": prop("string", "目标视频 BV 号（视频页内可省略）"),
        "like": prop("boolean", "true 表示点赞，false 表示取消点赞"),
      ], required: ["like"]))

    list.append(schema(
      name: "manage_favorite",
      description: "将指定视频加入或移出某个收藏夹（安全模式下会先向用户展示预览确认）。",
      properties: [
        "bvid": prop("string", "目标视频 BV 号（视频页内可省略）"),
        "folder_id": prop("integer", "目标收藏夹 ID（可先调用 get_favorite_folders 获取）"),
        "folder_title": prop("string", "可选，收藏夹名称用于确认展示"),
        "action": prop("string", "add（收藏）或 remove（取消收藏）"),
      ], required: ["folder_id", "action"]))

    return list
  }

  static func schema(
    name: String,
    description: String,
    properties: [String: AgentJSONValue],
    required: [String]
  ) -> AgentToolSchema {
    AgentToolSchema(
      name: name,
      description: description,
      parameters: [
        "type": .string("object"),
        "properties": .object(properties),
        "required": .array(required.map { .string($0) }),
      ])
  }

  static func prop(_ type: String, _ description: String) -> AgentJSONValue {
    .object(["type": .string(type), "description": .string(description)])
  }

  // MARK: - Execution Dispatch

  static func execute(
    call: AgentRawToolCall,
    videoContext: AgentVideoContext?,
    accountID: String?,
    permissionMode: AgentPermissionMode
  ) async throws -> AgentToolExecutionResult {
    let args = AgentJSONValue.parseObject(from: call.arguments)
    let ctx = videoContext ?? AgentAppBridge.shared.activeVideoContext
    if let appResult = try await executeAppTool(call: call, args: args, videoContext: ctx, accountID: accountID) {
      return appResult
    }
    if extendedMutationToolNames.contains(call.name) {
      return try await runGuardedMutation(
        call: call, args: args, videoContext: ctx,
        accountID: accountID, permissionMode: permissionMode)
    }
    switch call.name {
    case "get_current_video_context":
      return try runCurrentVideoContext(ctx)
    case "get_video_detail":
      return try await runVideoDetail(args: args, videoContext: ctx, accountID: accountID)
    case "get_video_subtitles":
      return try await runVideoSubtitles(args: args, videoContext: ctx, accountID: accountID)
    case "get_video_comments":
      return try await runVideoComments(args: args, videoContext: ctx, accountID: accountID)
    case "get_video_danmaku":
      return try runVideoDanmaku(args: args, videoContext: ctx)
    case "search_videos":
      return try await runSearchVideos(args: args, accountID: accountID)
    case "get_up_videos":
      return try await runUpVideos(args: args)
    case "get_popular_videos":
      return try await runPopularVideos(args: args)
    case "get_watch_later":
      return try await runWatchLater(args: args, accountID: accountID)
    case "get_watch_history":
      return try await runWatchHistory(args: args, accountID: accountID)
    case "get_favorite_folders":
      return try await runFavoriteFolders(args: args, accountID: accountID)
    case "seek_player":
      return try runSeekPlayer(args: args, videoContext: ctx)
    case "mark_skip_segments":
      return try runMarkSkipSegments(args: args, videoContext: ctx)
    case "enqueue_listen":
      return try await runEnqueueListen(args: args)
    case "manage_watch_later", "like_video", "manage_favorite":
      return try await runGuardedMutation(
        call: call, args: args, videoContext: ctx,
        accountID: accountID, permissionMode: permissionMode)
    default:
      return AgentToolExecutionResult(output: "未知工具：\(call.name)", preview: "未知工具")
    }
  }

  // MARK: - Read-Only Tool Implementations

  private static func runCurrentVideoContext(_ ctx: AgentVideoContext?) throws -> AgentToolExecutionResult {
    guard let ctx else {
      return AgentToolExecutionResult(output: "当前不在视频播放页。", preview: "无当前视频")
    }
    let v = ctx.video
    var lines: [String] = [
      "标题：\(v.title)",
      "BV号：\(v.bvid)" + (v.aid.map { " · AV\($0)" } ?? ""),
      "UP主：\(v.owner?.name ?? "未知")" + (v.owner?.mid.map { "（UID \($0)）" } ?? ""),
      "当前播放进度：\(clockText(ctx.currentSeconds))（\(Int(ctx.currentSeconds)) 秒）/ 总时长 \(clockText(ctx.durationSeconds))（\(Int(ctx.durationSeconds)) 秒）",
      "播放状态：\(ctx.isPlaying ? "正在播放" : "已暂停") · 倍速 \(ctx.playbackRate)x",
    ]
    if let stat = v.stat {
      let s = [
        stat.view.map { "播放 \($0)" },
        stat.like.map { "点赞 \($0)" },
        stat.coin.map { "投币 \($0)" },
        stat.favorite.map { "收藏 \($0)" },
        stat.danmaku.map { "弹幕 \($0)" },
        stat.reply.map { "评论 \($0)" },
      ].compactMap { $0 }.joined(separator: " · ")
      if !s.isEmpty { lines.append("数据：\(s)") }
    }
    if let pages = v.pages, pages.count > 1 {
      let currentPart = pages.first(where: { $0.cid == ctx.cid })
      let partDesc = pages.prefix(15).map { "P\($0.page) \($0.part)" }.joined(separator: "；")
      lines.append("分P（共 \(pages.count) P，当前 P\(currentPart?.page ?? 1)）：\(partDesc)")
    }
    if let desc = v.desc, !desc.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      lines.append("简介：\(desc.prefix(800))")
    }
    lines.append("已加载弹幕数：\(ctx.loadedBulletCount) · 可用字幕轨：\(ctx.loadedCaptionNames.joined(separator: ", "))")
    return AgentToolExecutionResult(
      output: lines.joined(separator: "\n"),
      preview: "\(v.bvid) @ \(clockText(ctx.currentSeconds))")
  }

  private static func runVideoDetail(
    args: [String: AgentJSONValue],
    videoContext: AgentVideoContext?,
    accountID: String?
  ) async throws -> AgentToolExecutionResult {
    let bvid = (args["bvid"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines))
      .flatMap { $0.isEmpty ? nil : $0 } ?? videoContext?.video.bvid
    guard let bvid, !bvid.isEmpty else { throw ServiceError("请提供视频 BV 号") }
    let v = try await BiliAPI.shared.detail(bvid)
    var lines: [String] = [
      "标题：\(v.title)",
      "BV号：\(v.bvid)" + (v.aid.map { " · AV\($0)" } ?? ""),
      "UP主：\(v.owner?.name ?? "未知")" + (v.owner?.mid.map { "（UID \($0)）" } ?? ""),
      "分区：\(v.tname ?? "未知") · 时长：\(clockText(Double(v.duration ?? 0)))",
    ]
    if let stat = v.stat {
      let s = [
        stat.view.map { "播放 \($0)" },
        stat.like.map { "点赞 \($0)" },
        stat.coin.map { "投币 \($0)" },
        stat.favorite.map { "收藏 \($0)" },
        stat.danmaku.map { "弹幕 \($0)" },
        stat.reply.map { "评论 \($0)" },
      ].compactMap { $0 }.joined(separator: " · ")
      if !s.isEmpty { lines.append("数据：\(s)") }
    }
    if let desc = v.desc, !desc.isEmpty { lines.append("简介：\(desc.prefix(1200))") }
    if let cid = v.cid ?? v.pages?.first?.cid {
      struct ConclusionEnvelope: Decodable { let code: Int, model_result: VideoSummary? }
      var q = ["bvid": v.bvid, "cid": String(cid)]
      if let mid = v.owner?.mid { q["up_mid"] = String(mid) }
      if let signed = try? await BiliAPI.shared.sign(q),
        let resp = try? await BiliAPI.shared.read(
          "/x/web-interface/view/conclusion/get", signed, expectedAccount: accountID,
          as: ConclusionEnvelope.self),
        resp.code == 0, let summary = resp.model_result
      {
        if let text = summary.summary, !text.isEmpty {
          lines.append("B站官方AI总结：\(text)")
        }
        if let outline = summary.outline, !outline.isEmpty {
          var pts: [String] = []
          for sec in outline {
            for p in sec.part_outline ?? [] {
              if let t = p.timestamp, let c = p.content {
                pts.append("[\(clockText(Double(t)))] \(c)")
              }
            }
          }
          if !pts.isEmpty { lines.append("官方大纲：\n" + pts.prefix(20).joined(separator: "\n")) }
        }
      }
    }
    let card = AgentVideoCard(
      bvid: v.bvid, aid: v.aid, title: v.title, cover: v.pic, author: v.owner?.name,
      duration: v.duration, views: v.stat?.view, danmaku: v.stat?.danmaku, note: nil)
    let cards: [AgentRichCard] = videoContext?.video.bvid == v.bvid
      ? [] : [.videos(id: UUID(), title: "视频详情", items: [card])]
    return AgentToolExecutionResult(
      output: lines.joined(separator: "\n"),
      preview: v.title,
      cards: cards)
  }

  private static func runVideoSubtitles(
    args: [String: AgentJSONValue],
    videoContext: AgentVideoContext?,
    accountID: String?
  ) async throws -> AgentToolExecutionResult {
    let requestedBvid = args["bvid"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
    let cues: [SubtitleCue]
    let targetBvid: String

    if (requestedBvid == nil || requestedBvid?.isEmpty == true || requestedBvid == videoContext?.video.bvid),
      let ctx = videoContext
    {
      targetBvid = ctx.video.bvid
      cues = try await ctx.loadSubtitles()
    } else if let bv = requestedBvid, !bv.isEmpty {
      targetBvid = bv
      let detail = try await BiliAPI.shared.detail(bv)
      guard let cid = detail.cid ?? detail.pages?.first?.cid else {
        return AgentToolExecutionResult(output: "该视频没有可用的分 P / 字幕。", preview: "无字幕")
      }
      let tracks = try await BiliAPI.shared.subtitles(bv, cid: cid, aid: detail.aid, expectedAccount: accountID)
      guard let first = tracks.first else {
        return AgentToolExecutionResult(output: "该视频没有公开字幕（可能需要先登录 B 站账号或该视频未生成字幕）。", preview: "无字幕")
      }
      cues = try await BiliAPI.shared.cues(first)
    } else {
      throw ServiceError("请提供视频 BV 号")
    }

    guard !cues.isEmpty else {
      return AgentToolExecutionResult(
        output: "视频 \(targetBvid) 暂无可用字幕（可改用评论/简介或附带画面截帧来分析）。",
        preview: "无可用字幕")
    }

    let mode = (args["mode"]?.stringValue ?? "summary").lowercased()
    let formatted: String
    switch mode {
    case "around":
      let center = args["around_seconds"]?.doubleValue ?? videoContext?.currentSeconds ?? 0
      let window = max(10, min(300, args["window_seconds"]?.doubleValue ?? 60))
      formatted = AgentSubtitleFormatting.formatWindow(cues, start: max(0, center - window), end: center + window)
    case "range":
      let start = max(0, args["start_seconds"]?.doubleValue ?? 0)
      let end = max(start + 10, args["end_seconds"]?.doubleValue ?? (start + 120))
      formatted = AgentSubtitleFormatting.formatWindow(cues, start: start, end: end)
    case "search":
      let q = args["query"]?.stringValue ?? ""
      formatted = AgentSubtitleFormatting.search(cues, query: q)
    default:
      formatted = AgentSubtitleFormatting.formatTranscript(cues)
    }
    return AgentToolExecutionResult(
      output: "视频 \(targetBvid) 字幕（共 \(cues.count) 条）：\n\(formatted)",
      preview: "共 \(cues.count) 条字幕")
  }

  private static func runVideoComments(
    args: [String: AgentJSONValue],
    videoContext: AgentVideoContext?,
    accountID: String?
  ) async throws -> AgentToolExecutionResult {
    let requestedBvid = args["bvid"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
    let bvid = (requestedBvid?.isEmpty == false ? requestedBvid : nil) ?? videoContext?.video.bvid
    guard let bvid else { throw ServiceError("请提供视频 BV 号") }

    let aid: Int64
    if bvid == videoContext?.video.bvid, let existing = videoContext?.video.aid ?? ArchiveNumber.av(bvid) {
      aid = existing
    } else if let decoded = ArchiveNumber.av(bvid) {
      aid = decoded
    } else {
      let detail = try await BiliAPI.shared.detail(bvid)
      guard let fetched = detail.aid ?? ArchiveNumber.av(detail.bvid) else {
        throw ServiceError("无法解析视频 AV 号")
      }
      aid = fetched
    }

    let sortStr = (args["sort"]?.stringValue ?? "hot").lowercased()
    let sort = sortStr == "time" ? 2 : 3
    let limit = max(5, min(30, args["limit"]?.intValue ?? 20))
    let page = try await BiliAPI.shared.replies(
      oid: aid, type: 1, root: nil, sort: sort, cursor: nil, expectedViewer: accountID)
    let items = Array(page.items.prefix(limit))
    guard !items.isEmpty else {
      return AgentToolExecutionResult(output: "该视频暂无评论或评论区未开放。", preview: "0 条评论")
    }
    let lines = items.enumerated().map { idx, r in
      let author = r.member?.uname ?? "匿名"
      let likes = r.like ?? 0
      let replies = r.rcount ?? 0
      let badge = r.likedByOwner ? " [UP主赞过]" : ""
      let body = r.content.message.replacingOccurrences(of: "\n", with: " ").prefix(220)
      return "\(idx + 1). \(author)（👍\(likes) 💬\(replies)\(badge)）：\(body)"
    }
    return AgentToolExecutionResult(
      output: "视频 \(bvid) 评论（\(sortStr == "time" ? "最新" : "最热")，共 \(items.count) 条）：\n"
        + lines.joined(separator: "\n"),
      preview: "已读 \(items.count) 条评论")
  }

  private static func runVideoDanmaku(
    args: [String: AgentJSONValue],
    videoContext: AgentVideoContext?
  ) throws -> AgentToolExecutionResult {
    guard let ctx = videoContext else {
      return AgentToolExecutionResult(output: "当前不在视频播放页，无法读取实时弹幕。", preview: "无弹幕")
    }
    let around = args["around_seconds"]?.doubleValue
    let window = max(5, min(180, args["window_seconds"]?.doubleValue ?? 30))
    let limit = max(10, min(80, args["limit"]?.intValue ?? 45))
    let sample = ctx.sampleDanmaku(around: around, windowSeconds: window, limit: limit)
    guard !sample.isEmpty else {
      return AgentToolExecutionResult(output: "当前范围内没有加载到弹幕。", preview: "0 条弹幕")
    }
    let lines = sample.map { "[\(clockText($0.time))] \($0.text)" }
    return AgentToolExecutionResult(
      output: "视频弹幕采样（\(sample.count) 条）：\n" + lines.joined(separator: "\n"),
      preview: "采样 \(sample.count) 条弹幕")
  }

  private static func runSearchVideos(
    args: [String: AgentJSONValue],
    accountID: String?
  ) async throws -> AgentToolExecutionResult {
    guard let keyword = args["keyword"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
      !keyword.isEmpty
    else { throw ServiceError("搜索关键词不能为空") }
    let order = args["order"]?.stringValue ?? "totalrank"
    let page = max(1, args["page"]?.intValue ?? 1)
    let limit = max(1, min(12, args["limit"]?.intValue ?? 8))
    let res = try await BiliAPI.shared.findVideos(keyword, order: order, duration: 0, page: page, owner: accountID)
    let items = Array(res.items.prefix(limit))
    guard !items.isEmpty else {
      return AgentToolExecutionResult(output: "没有搜索到与「\(keyword)」相关的视频。", preview: "0 个结果")
    }
    let cards = items.map {
      AgentVideoCard(
        bvid: $0.bvid, aid: $0.aid, title: $0.title, cover: $0.pic, author: $0.owner?.name,
        duration: $0.duration, views: $0.stat?.view, danmaku: $0.stat?.danmaku, note: nil)
    }
    let summary = items.enumerated().map { idx, v in
      let viewStr = v.stat?.view.map { HomeCardStyle.count($0) + "播放" } ?? ""
      let dur = v.duration.map { clockText(Double($0)) } ?? ""
      return "\(idx + 1). [\(v.bvid)] \(v.title) — UP:\(v.owner?.name ?? "未知") \(viewStr) \(dur)"
    }.joined(separator: "\n")
    return AgentToolExecutionResult(
      output: "搜索「\(keyword)」找到 \(items.count) 个视频：\n\(summary)",
      preview: "找到 \(items.count) 个视频",
      cards: [.videos(id: UUID(), title: "搜索：\(keyword)", items: cards)])
  }

  private static func runUpVideos(args: [String: AgentJSONValue]) async throws -> AgentToolExecutionResult {
    guard let mid = args["mid"]?.int64Value, mid > 0 else { throw ServiceError("请提供有效的 UP 主 UID (mid)") }
    let keyword = args["keyword"]?.stringValue ?? ""
    let page = max(1, args["page"]?.intValue ?? 1)
    let limit = max(1, min(12, args["limit"]?.intValue ?? 8))
    let res = try await BiliAPI.shared.uploads(uid: mid, page: page, keyword: keyword)
    let items = Array(res.items.prefix(limit))
    guard !items.isEmpty else {
      return AgentToolExecutionResult(output: "未找到 UID \(mid) 的投稿视频。", preview: "0 条投稿")
    }
    let cards = items.map {
      AgentVideoCard(
        bvid: $0.bvid, aid: $0.aid, title: $0.title, cover: $0.pic, author: $0.owner?.name,
        duration: $0.duration, views: $0.stat?.view, danmaku: $0.stat?.danmaku, note: nil)
    }
    let lines = items.enumerated().map { "\($0 + 1). [\($1.bvid)] \($1.title)" }.joined(separator: "\n")
    return AgentToolExecutionResult(
      output: "UP 主（UID \(mid)）投稿（\(items.count) 条）：\n\(lines)",
      preview: "\(items.count) 条投稿",
      cards: [.videos(id: UUID(), title: items.first?.owner?.name.map { "\($0) 的投稿" } ?? "UP 主投稿", items: cards)])
  }

  private static func runPopularVideos(args: [String: AgentJSONValue]) async throws -> AgentToolExecutionResult {
    let page = max(1, args["page"]?.intValue ?? 1)
    let limit = max(1, min(12, args["limit"]?.intValue ?? 8))
    let res = try await BiliAPI.shared.popular(page)
    let items = Array(res.items.prefix(limit))
    let cards = items.map {
      AgentVideoCard(
        bvid: $0.bvid, aid: $0.aid, title: $0.title, cover: $0.pic, author: $0.owner?.name,
        duration: $0.duration, views: $0.stat?.view, danmaku: $0.stat?.danmaku, note: $0.recommendationReason)
    }
    let lines = items.enumerated().map { idx, v in
      let views = v.stat?.view.map { HomeCardStyle.count($0) } ?? ""
      return "\(idx + 1). [\(v.bvid)] \(v.title) — \(v.owner?.name ?? "") (\(views))"
    }.joined(separator: "\n")
    return AgentToolExecutionResult(
      output: "全站热门第 \(page) 页（\(items.count) 条）：\n\(lines)",
      preview: "\(items.count) 条热门",
      cards: cards.isEmpty ? [] : [.videos(id: UUID(), title: "全站热门", items: cards)])
  }

  private static func runWatchLater(
    args: [String: AgentJSONValue],
    accountID: String?
  ) async throws -> AgentToolExecutionResult {
    guard let uid = accountID, !uid.isEmpty else {
      throw ServiceError("查看稍后再看需要先登录 B 站账号")
    }
    let keyword = args["keyword"]?.stringValue ?? ""
    let page = max(1, args["page"]?.intValue ?? 1)
    let limit = max(1, min(20, args["limit"]?.intValue ?? 15))
    let res = try await BiliAPI.shared.later(page: page, keyword: keyword, uid: uid)
    let items = Array(res.items.prefix(limit))
    guard !items.isEmpty else {
      return AgentToolExecutionResult(output: "稍后再看列表为空。", preview: "0 条")
    }
    let cards = items.compactMap { item -> AgentVideoCard? in
      guard let bvid = item.bvid, !bvid.isEmpty else { return nil }
      return AgentVideoCard(
        bvid: bvid, aid: item.resource, title: item.name, cover: item.pic ?? "",
        author: item.owner?.name, duration: item.duration, views: item.stat?.view,
        danmaku: item.stat?.danmaku, note: item.progressText)
    }
    let lines = items.enumerated().map { idx, m in
      "\(idx + 1). [\(m.bvid ?? m.id)] \(m.name) — \(m.owner?.name ?? "") \(m.progressText ?? "")"
    }.joined(separator: "\n")
    return AgentToolExecutionResult(
      output: "稍后再看（共 \(res.reportedTotal ?? items.count) 条，当前显示 \(items.count) 条）：\n\(lines)",
      preview: "稍后再看 \(items.count) 条",
      cards: cards.isEmpty ? [] : [.videos(id: UUID(), title: "稍后再看", items: Array(cards.prefix(8)))])
  }

  private static func runWatchHistory(
    args: [String: AgentJSONValue],
    accountID: String?
  ) async throws -> AgentToolExecutionResult {
    guard let uid = accountID, !uid.isEmpty else {
      throw ServiceError("查看观看历史需要先登录 B 站账号")
    }
    let keyword = args["keyword"]?.stringValue ?? ""
    let limit = max(1, min(20, args["limit"]?.intValue ?? 15))
    let res = try await BiliAPI.shared.history(cursor: nil, term: keyword, uid: uid)
    let items = Array(res.items.prefix(limit))
    guard !items.isEmpty else {
      return AgentToolExecutionResult(output: "暂无匹配的观看历史。", preview: "0 条历史")
    }
    let cards = items.map {
      AgentVideoCard(
        bvid: $0.bvid, aid: $0.aid, title: $0.title, cover: $0.pic, author: $0.owner?.name,
        duration: $0.duration, views: $0.stat?.view, danmaku: $0.stat?.danmaku, note: nil)
    }
    let lines = items.enumerated().map { "\($0 + 1). [\($1.bvid)] \($1.title) — \($1.owner?.name ?? "")" }
      .joined(separator: "\n")
    return AgentToolExecutionResult(
      output: "最近观看历史（\(items.count) 条）：\n\(lines)",
      preview: "历史 \(items.count) 条",
      cards: [.videos(id: UUID(), title: "观看历史", items: Array(cards.prefix(8)))])
  }

  private static func runFavoriteFolders(
    args: [String: AgentJSONValue],
    accountID: String?
  ) async throws -> AgentToolExecutionResult {
    guard let uid = accountID, !uid.isEmpty else {
      throw ServiceError("查看收藏夹需要先登录 B 站账号")
    }
    if let folderID = args["folder_id"]?.int64Value, folderID > 0 {
      let keyword = args["keyword"]?.stringValue ?? ""
      let page = max(1, args["page"]?.intValue ?? 1)
      let res = try await BiliAPI.shared.favoriteMedia(folderID, page: page, term: keyword, user: uid)
      let items = Array(res.items.prefix(15))
      guard !items.isEmpty else {
        return AgentToolExecutionResult(output: "收藏夹 \(folderID) 中没有匹配内容。", preview: "0 条内容")
      }
      let cards = items.compactMap { m -> AgentVideoCard? in
        guard let bvid = m.bvid ?? m.bv_id, !bvid.isEmpty else { return nil }
        return AgentVideoCard(
          bvid: bvid, aid: m.number, title: m.displayName, cover: m.cover ?? "",
          author: m.upper?.name, duration: m.duration,
          views: m.cnt_info?.play.map { Int(clamping: $0) },
          danmaku: m.cnt_info?.danmaku.map { Int(clamping: $0) }, note: nil)
      }
      let lines = items.enumerated().map { idx, m in
        "\(idx + 1). [\(m.bvid ?? m.bv_id ?? String(m.number))] \(m.displayName) — \(m.upper?.name ?? "")"
      }.joined(separator: "\n")
      return AgentToolExecutionResult(
        output: "收藏夹 \(folderID) 内容（\(items.count) 条）：\n\(lines)",
        preview: "\(items.count) 条收藏",
        cards: cards.isEmpty ? [] : [.videos(id: UUID(), title: "收藏夹内容", items: Array(cards.prefix(8)))])
    }

    let folders = try await BiliAPI.shared.folders(uid: uid, expectedAccount: uid)
    guard !folders.isEmpty else {
      return AgentToolExecutionResult(output: "未找到创建的收藏夹。", preview: "0 个收藏夹")
    }
    let lines = folders.map {
      "ID: \($0.id) · \($0.title)（\($0.media_count ?? 0) 个内容，\($0.isPublic ? "公开" : "私密")）"
    }.joined(separator: "\n")
    return AgentToolExecutionResult(
      output: "我的收藏夹（\(folders.count) 个）：\n\(lines)",
      preview: "\(folders.count) 个收藏夹")
  }

  // MARK: - Player Action Tools

  private static func runSeekPlayer(
    args: [String: AgentJSONValue],
    videoContext: AgentVideoContext?
  ) throws -> AgentToolExecutionResult {
    guard let ctx = videoContext else {
      return AgentToolExecutionResult(output: "当前不在视频播放页，无法跳转进度。", preview: "无播放器")
    }
    guard let seconds = args["seconds"]?.doubleValue, seconds.isFinite, seconds >= 0 else {
      throw ServiceError("跳转秒数无效")
    }
    let clamped = ctx.durationSeconds > 0 ? min(seconds, ctx.durationSeconds) : seconds
    let label = args["label"]?.stringValue ?? "跳转位置"
    ctx.seekAction(clamped)
    return AgentToolExecutionResult(
      output: "已将播放器跳转到 \(clockText(clamped))（\(Int(clamped)) 秒）。",
      preview: "跳至 \(clockText(clamped))",
      cards: [.timestamps(id: UUID(), items: [AgentTimestampItem(seconds: clamped, label: label)])])
  }

  private static func runMarkSkipSegments(
    args: [String: AgentJSONValue],
    videoContext: AgentVideoContext?
  ) throws -> AgentToolExecutionResult {
    guard let ctx = videoContext else {
      return AgentToolExecutionResult(output: "当前不在视频播放页，无法标记跳过片段。", preview: "无播放器")
    }
    guard let rawList = args["segments"]?.arrayValue, !rawList.isEmpty else {
      return AgentToolExecutionResult(output: "未提供有效的片段列表。", preview: "0 个片段")
    }
    var items: [AgentSkipSegmentItem] = []
    for raw in rawList.prefix(20) {
      guard let start = raw["start"]?.doubleValue,
        let end = raw["end"]?.doubleValue,
        start.isFinite, end.isFinite, start >= 0, end > start
      else { continue }
      let cat = raw["category"]?.stringValue ?? "sponsor"
      let label = raw["label"]?.stringValue ?? (SponsorCategory.all.first(where: { $0.id == cat })?.title ?? "片段")
      items.append(AgentSkipSegmentItem(
        id: UUID().uuidString, category: cat, start: start, end: end, label: label, applied: true))
    }
    guard !items.isEmpty else {
      return AgentToolExecutionResult(output: "所有片段时间范围均无效。", preview: "0 个有效片段")
    }
    let added = ctx.applySkipSegments(items)
    let summary = items.map { "[\(clockText($0.start))–\(clockText($0.end))] \($0.categoryTitle)：\($0.label)" }
      .joined(separator: "\n")
    return AgentToolExecutionResult(
      output: "已将 \(added) 个 AI 识别片段写入播放器进度条（播到跳过类片段会自动跳过）：\n\(summary)",
      preview: "已标记 \(items.count) 段",
      cards: [.skipSegments(id: UUID(), bvid: ctx.video.bvid, items: items)])
  }

  private static func runEnqueueListen(args: [String: AgentJSONValue]) async throws -> AgentToolExecutionResult {
    let bvids = (args["bvids"]?.arrayValue ?? []).compactMap { $0.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
    guard !bvids.isEmpty else { throw ServiceError("请提供至少一个 BV 号") }
    var added: [String] = []
    for bv in bvids.prefix(10) {
      if let detail = try? await BiliAPI.shared.detail(bv),
        let cid = detail.cid ?? detail.pages?.first?.cid
      {
        ListenQueue.shared.add(ListenTrack(detail, cid: cid))
        added.append(detail.title)
      }
    }
    guard !added.isEmpty else { throw ServiceError("未能读取视频信息以加入听视频队列") }
    return AgentToolExecutionResult(
      output: "已加入「听视频」待播队列（\(added.count) 个）：" + added.joined(separator: "、"),
      preview: "已加 \(added.count) 首待播")
  }

  // MARK: - Guarded Bilibili Write Tools (Dry-Run + Execute + Undo)

  private static func runGuardedMutation(
    call: AgentRawToolCall,
    args: [String: AgentJSONValue],
    videoContext: AgentVideoContext?,
    accountID: String?,
    permissionMode: AgentPermissionMode
  ) async throws -> AgentToolExecutionResult {
    guard let uid = accountID, !uid.isEmpty else {
      throw ServiceError("执行该 B 站写操作需要先登录账号")
    }
    let plan = try buildMutationPlan(call: call, args: args, videoContext: videoContext)
    let autoRun: Bool
    switch permissionMode {
    case .yolo:
      autoRun = true
    case .auto:
      autoRun = plan.isLowRiskReversible
    case .safe:
      autoRun = false
    }

    if autoRun {
      let receipt = try await performMutation(
        toolName: call.name, argumentsJSON: plan.normalizedArgsJSON, accountID: uid)
      return AgentToolExecutionResult(output: receipt, preview: receipt)
    }

    let pending = AgentPendingAction(
      id: UUID(),
      toolCallID: call.id,
      toolName: call.name,
      title: plan.title,
      summary: plan.summary,
      previewItems: plan.previewItems,
      argumentsJSON: plan.normalizedArgsJSON,
      undoable: plan.undoable,
      state: .pending)
    return AgentToolExecutionResult(
      output: "已生成待确认的操作计划「\(plan.title)」（共 \(plan.previewItems.count) 项），等待用户在界面上点击「确认执行」或「取消」。请向用户简洁说明该计划并提示确认。",
      preview: "等待用户确认",
      pendingAction: pending)
  }

  struct MutationPlan {
    let title: String
    let summary: String
    let previewItems: [String]
    let normalizedArgsJSON: String
    let isLowRiskReversible: Bool
    let undoable: Bool
  }

  private static func buildMutationPlan(
    call: AgentRawToolCall,
    args: [String: AgentJSONValue],
    videoContext: AgentVideoContext?
  ) throws -> MutationPlan {
    if let extended = try buildExtendedMutationPlan(call: call, args: args, videoContext: videoContext) {
      return extended
    }
    let encoder = JSONEncoder()
    switch call.name {
    case "manage_watch_later":
      let action = (args["action"]?.stringValue ?? "add").lowercased()
      guard action == "add" || action == "remove" else { throw ServiceError("action 须为 add 或 remove") }
      let bvids = (args["bvids"]?.arrayValue ?? [])
        .compactMap { $0.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { ArchiveNumber.av($0) != nil }
      guard !bvids.isEmpty else { throw ServiceError("未提供有效的 BV 号") }
      let reason = args["reason"]?.stringValue ?? ""
      let normalized: AgentJSONValue = .object([
        "action": .string(action),
        "bvids": .array(bvids.map { .string($0) }),
      ])
      let data = try encoder.encode(normalized)
      let verb = action == "add" ? "加入稍后再看" : "移出稍后再看"
      return MutationPlan(
        title: "\(verb)（\(bvids.count) 个视频）",
        summary: reason.isEmpty ? "将对以下视频执行「\(verb)」" : reason,
        previewItems: bvids,
        normalizedArgsJSON: String(decoding: data, as: UTF8.self),
        isLowRiskReversible: action == "add" && bvids.count <= 3,
        undoable: true)

    case "like_video":
      let bvid = (args["bvid"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines))
        .flatMap { $0.isEmpty ? nil : $0 } ?? videoContext?.video.bvid
      guard let bvid, ArchiveNumber.av(bvid) != nil else { throw ServiceError("未提供有效的视频 BV 号") }
      let like = args["like"]?.boolValue ?? true
      let normalized: AgentJSONValue = .object(["bvid": .string(bvid), "like": .bool(like)])
      let data = try encoder.encode(normalized)
      let title = like ? "点赞视频" : "取消点赞"
      return MutationPlan(
        title: title,
        summary: "\(title)：\(bvid)",
        previewItems: [bvid],
        normalizedArgsJSON: String(decoding: data, as: UTF8.self),
        isLowRiskReversible: true,
        undoable: true)

    case "manage_favorite":
      let bvid = (args["bvid"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines))
        .flatMap { $0.isEmpty ? nil : $0 } ?? videoContext?.video.bvid
      guard let bvid, ArchiveNumber.av(bvid) != nil else { throw ServiceError("未提供有效的视频 BV 号") }
      guard let folderID = args["folder_id"]?.int64Value, folderID > 0 else {
        throw ServiceError("请提供有效的收藏夹 ID")
      }
      let action = (args["action"]?.stringValue ?? "add").lowercased()
      guard action == "add" || action == "remove" else { throw ServiceError("action 须为 add 或 remove") }
      let folderTitle = args["folder_title"]?.stringValue ?? "收藏夹 \(folderID)"
      let normalized: AgentJSONValue = .object([
        "bvid": .string(bvid),
        "folder_id": .number(Double(folderID)),
        "action": .string(action),
      ])
      let data = try encoder.encode(normalized)
      let verb = action == "add" ? "收藏到" : "移出"
      return MutationPlan(
        title: "\(verb)「\(folderTitle)」",
        summary: "目标视频：\(bvid)",
        previewItems: ["\(bvid) → \(folderTitle)"],
        normalizedArgsJSON: String(decoding: data, as: UTF8.self),
        isLowRiskReversible: action == "add",
        undoable: true)

    default:
      throw ServiceError("不支持的写入工具：\(call.name)")
    }
  }

  /// Executes an approved mutation action (or its inverse when `undo` is true).
  static func performMutation(
    toolName: String,
    argumentsJSON: String,
    accountID: String?,
    undo: Bool = false
  ) async throws -> String {
    guard let uid = accountID, !uid.isEmpty else {
      throw ServiceError("请先登录 B 站账号")
    }
    let args = AgentJSONValue.parseObject(from: argumentsJSON)
    if let extendedResult = try await performExtendedMutation(
      toolName: toolName, args: args, accountID: uid, undo: undo)
    {
      return extendedResult
    }
    switch toolName {
    case "manage_watch_later":
      let rawAction = (args["action"]?.stringValue ?? "add").lowercased()
      let effectiveAdd = undo ? (rawAction != "add") : (rawAction == "add")
      let bvids = (args["bvids"]?.arrayValue ?? []).compactMap(\.stringValue)
      guard !bvids.isEmpty else { throw ServiceError("无目标视频") }
      if effectiveAdd {
        for bv in bvids {
          try await BiliAPI.shared.submit("/x/v2/history/toview/add", ["bvid": bv], expectedAccount: uid)
        }
        return undo ? "已撤销：重新加入稍后再看（\(bvids.count) 个）" : "已加入稍后再看（\(bvids.count) 个）"
      } else {
        let aids = bvids.compactMap(ArchiveNumber.av).map(String.init)
        guard !aids.isEmpty else { throw ServiceError("无法解析视频 AV 号") }
        try await BiliAPI.shared.submit(
          "/x/v2/history/toview/v2/dels", ["resources": aids.joined(separator: ",")], expectedAccount: uid)
        return undo ? "已撤销：移出稍后再看（\(aids.count) 个）" : "已移出稍后再看（\(aids.count) 个）"
      }

    case "like_video":
      guard let bvid = args["bvid"]?.stringValue, ArchiveNumber.av(bvid) != nil else {
        throw ServiceError("视频 BV 号无效")
      }
      let rawLike = args["like"]?.boolValue ?? true
      let effectiveLike = undo ? !rawLike : rawLike
      try await BiliAPI.shared.submit(
        "/x/web-interface/archive/like",
        ["bvid": bvid, "like": effectiveLike ? "1" : "2"],
        expectedAccount: uid)
      if undo {
        return effectiveLike ? "已撤销：恢复点赞 \(bvid)" : "已撤销：取消点赞 \(bvid)"
      }
      return effectiveLike ? "已点赞 \(bvid)" : "已取消点赞 \(bvid)"

    case "manage_favorite":
      guard let bvid = args["bvid"]?.stringValue, let aid = ArchiveNumber.av(bvid),
        let folderID = args["folder_id"]?.int64Value, folderID > 0
      else { throw ServiceError("视频或收藏夹参数无效") }
      let rawAction = (args["action"]?.stringValue ?? "add").lowercased()
      let effectiveAdd = undo ? (rawAction != "add") : (rawAction == "add")
      try await BiliAPI.shared.submit(
        "/x/v3/fav/resource/batch-deal",
        [
          "resources": "\(aid):2",
          "add_media_ids": effectiveAdd ? String(folderID) : "",
          "del_media_ids": effectiveAdd ? "" : String(folderID),
        ],
        expectedAccount: uid)
      if undo {
        return effectiveAdd ? "已撤销：恢复收藏 \(bvid)" : "已撤销：移出收藏 \(bvid)"
      }
      return effectiveAdd ? "已收藏 \(bvid)" : "已移出收藏 \(bvid)"

    default:
      throw ServiceError("不支持执行操作：\(toolName)")
    }
  }
}
