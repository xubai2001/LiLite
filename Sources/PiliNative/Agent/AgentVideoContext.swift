import AVFoundation
import Foundation
import ImageIO
import UIKit

/// Live playback bridge connecting the Agent to an active video page (`DetailView`).
@MainActor final class AgentVideoContext {
  let video: Video
  let cid: Int64?
  weak var model: PlayerModel?
  let accountID: String?
  let seekAction: @MainActor (Double) -> Void
  let setFullscreenAction: (@MainActor (Bool) -> Void)?
  let isFullscreenProvider: (@MainActor () -> Bool)?
  let reloadAction: (@MainActor () -> Void)?
  let selectPartAction: (@MainActor (Int64) -> Void)?

  init(
    video: Video,
    cid: Int64?,
    model: PlayerModel,
    accountID: String?,
    seek: @escaping @MainActor (Double) -> Void,
    setFullscreen: (@MainActor (Bool) -> Void)? = nil,
    isFullscreen: (@MainActor () -> Bool)? = nil,
    reload: (@MainActor () -> Void)? = nil,
    selectPart: (@MainActor (Int64) -> Void)? = nil
  ) {
    self.video = video
    self.cid = cid
    self.model = model
    self.accountID = accountID
    self.seekAction = seek
    self.setFullscreenAction = setFullscreen
    self.isFullscreenProvider = isFullscreen
    self.reloadAction = reload
    self.selectPartAction = selectPart
  }

  var currentSeconds: Double {
    guard let s = model?.seconds, s.isFinite else { return 0 }
    return max(0, s)
  }

  var durationSeconds: Double {
    if let d = model?.duration, d.isFinite && d > 0 { return d }
    if let cid, let part = video.pages?.first(where: { $0.cid == cid })?.duration, part > 0 {
      return Double(part)
    }
    return Double(video.duration ?? 0)
  }

  var isPlaying: Bool { model?.playing ?? false }
  var playbackRate: Float { model?.rate ?? 1 }
  var loadedBulletCount: Int { model?.bullets.count ?? 0 }
  var loadedCaptionNames: [String] { model?.captions.tracks.map(\.name) ?? [] }
  var isMuted: Bool { model?.engine.isMuted ?? false }
  var volume: Float { model?.engine.presentationVolume ?? 1 }
  var danmakuVisible: Bool { model?.preferences.bullets ?? true }
  var isFullscreen: Bool { isFullscreenProvider?() ?? false }

  // MARK: - Live Player Control Actions

  func setPlaying(_ shouldPlay: Bool) -> String {
    guard let model else { return "播放器未就绪" }
    if shouldPlay {
      if !model.playing { model.toggle() }
      return "已开始播放（当前进度 \(clockText(currentSeconds))）"
    } else {
      if model.playing { model.toggle() }
      return "已暂停播放（当前进度 \(clockText(currentSeconds))）"
    }
  }

  func togglePlayPause() -> String {
    guard let model else { return "播放器未就绪" }
    model.toggle()
    return model.playing ? "已继续播放" : "已暂停播放"
  }

  func seekRelative(_ delta: Double) -> String {
    let maxD = durationSeconds > 0 ? durationSeconds : Double.greatestFiniteMagnitude
    let target = min(maxD, max(0, currentSeconds + delta))
    seekAction(target)
    let dir = delta >= 0 ? "快进 \(Int(delta.rounded())) 秒" : "快退 \(Int((-delta).rounded())) 秒"
    return "已\(dir)，当前位置：\(clockText(target))"
  }

  func setRate(_ rate: Float) throws -> String {
    guard let model else { throw ServiceError("播放器未就绪") }
    guard rate.isFinite, (0.25...5.0).contains(rate) else {
      throw ServiceError("倍速须在 0.25× 到 5.0× 之间")
    }
    model.rate = rate
    return "已将当前播放倍速设为 \(Double(rate).formatted())×"
  }

  func setMuted(_ muted: Bool) -> String {
    guard let model else { return "播放器未就绪" }
    model.engine.isMuted = muted
    return muted ? "已静音" : "已取消静音"
  }

  func setVolume(_ value: Float) throws -> String {
    guard let model else { throw ServiceError("播放器未就绪") }
    guard value.isFinite, (0...1).contains(value) else {
      throw ServiceError("音量须在 0.0 到 1.0 之间")
    }
    model.engine.isMuted = value <= 0.001
    model.engine.presentationVolume = value
    return "已将播放器音量调至 \(Int((value * 100).rounded()))%"
  }

  func setDanmakuVisible(_ visible: Bool) -> String {
    guard let model else { return "播放器未就绪" }
    model.preferences.bullets = visible
    return visible ? "已开启当前视频弹幕" : "已关闭当前视频弹幕"
  }

  func selectSubtitle(query: String) async -> String {
    guard let model else { return "播放器未就绪" }
    let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
    let lower = trimmed.lowercased()
    if trimmed.isEmpty || ["off", "none", "close", "关闭", "隐藏", "无"].contains(lower) {
      await model.captions.select(nil)
      return "已关闭当前视频字幕"
    }
    let tracks = model.captions.tracks
    guard !tracks.isEmpty else { return "当前视频没有可用字幕轨" }
    if let hit = tracks.first(where: {
      $0.id.lowercased() == lower || $0.name.localizedCaseInsensitiveContains(trimmed)
    }) {
      await model.captions.select(hit.id)
      return "已切换字幕为：\(hit.name)"
    }
    if ["on", "auto", "开启", "打开", "默认", "中文"].contains(lower) {
      let best = tracks.first(where: { $0.name.contains("中文") }) ?? tracks[0]
      await model.captions.select(best.id)
      return "已开启字幕：\(best.name)"
    }
    let available = tracks.map(\.name).joined(separator: "、")
    return "未找到匹配「\(trimmed)」的字幕轨。当前可用字幕：\(available)"
  }

  func qualityLabel(for id: Int) -> String {
    switch id {
    case 127: return "8K 超高清"
    case 126: return "杜比视界"
    case 125: return "HDR 真彩"
    case 120: return "4K 超清"
    case 116: return "1080P60"
    case 112: return "1080P+"
    case 80: return "1080P"
    case 64: return "720P"
    case 32: return "480P"
    case 16: return "360P"
    default: return "画质 \(id)"
    }
  }

  func switchQuality(target: String) async throws -> String {
    guard let model else { throw ServiceError("播放器未就绪") }
    let offered = model.availableQualities
    guard !offered.isEmpty else { throw ServiceError("当前视频暂无可切换的画质列表") }
    let trimmed = target.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    var chosenID: Int?
    if let num = Int(trimmed), offered.contains(num) {
      chosenID = num
    } else if ["highest", "best", "max", "最高", "最清晰"].contains(trimmed) {
      chosenID = offered.max()
    } else if ["lowest", "min", "最低", "省流"].contains(trimmed) {
      chosenID = offered.min()
    } else {
      chosenID = offered.first(where: { qualityLabel(for: $0).lowercased().contains(trimmed) })
    }
    guard let id = chosenID else {
      let list = offered.map { "\($0)(\(qualityLabel(for: $0)))" }.joined(separator: "、")
      throw ServiceError("未找到匹配「\(target)」的画质。当前可选：\(list)")
    }
    await model.changeQuality(id, manualVideo: true)
    if let err = model.qualityError, !err.isEmpty {
      throw ServiceError("画质切换失败：\(err)")
    }
    return "已将画质切换为：\(qualityLabel(for: id))"
  }

  func setFullscreen(_ on: Bool) -> String {
    guard let setFullscreenAction else { return "当前页面不支持切换全屏" }
    setFullscreenAction(on)
    return on ? "已进入全屏播放" : "已退出全屏播放"
  }

  func reloadStream() -> String {
    guard let reloadAction else { return "当前页面不支持重载播放" }
    reloadAction()
    return "已重新加载视频流"
  }

  func selectPart(_ target: String) throws -> String {
    guard let selectPartAction else { throw ServiceError("当前页面不支持切换分 P") }
    guard let pages = video.pages, pages.count > 1 else {
      throw ServiceError("该视频只有一个分 P")
    }
    let trimmed = target.trimmingCharacters(in: .whitespacesAndNewlines)
    if let n = Int(trimmed) {
      if let byNumber = pages.first(where: { $0.page == n }) {
        selectPartAction(byNumber.cid)
        return "已切换到第 \(byNumber.page) P：\(byNumber.part)"
      }
      if pages.indices.contains(n - 1) {
        let p = pages[n - 1]
        selectPartAction(p.cid)
        return "已切换到第 \(p.page) P：\(p.part)"
      }
    }
    if let cidNum = Int64(trimmed), let hit = pages.first(where: { $0.cid == cidNum }) {
      selectPartAction(hit.cid)
      return "已切换到第 \(hit.page) P：\(hit.part)"
    }
    let lower = trimmed.lowercased()
    if ["next", "下一p", "下一个", "下一集"].contains(lower),
       let curCID = cid, let idx = pages.firstIndex(where: { $0.cid == curCID }), idx + 1 < pages.count {
      let next = pages[idx + 1]
      selectPartAction(next.cid)
      return "已切换到下一 P（P\(next.page)）：\(next.part)"
    }
    if ["prev", "previous", "上一p", "上一个", "上一集"].contains(lower),
       let curCID = cid, let idx = pages.firstIndex(where: { $0.cid == curCID }), idx > 0 {
      let prev = pages[idx - 1]
      selectPartAction(prev.cid)
      return "已切换到上一 P（P\(prev.page)）：\(prev.part)"
    }
    if let hit = pages.first(where: { $0.part.localizedCaseInsensitiveContains(trimmed) }) {
      selectPartAction(hit.cid)
      return "已切换到第 \(hit.page) P：\(hit.part)"
    }
    throw ServiceError("未找到匹配「\(trimmed)」的分 P（共 \(pages.count) P）")
  }

  func playerStatusSummary() -> String {
    var lines: [String] = [
      "当前播放视频：\(video.title)（\(video.bvid)）",
      "状态：\(isPlaying ? "播放中" : "已暂停") · 进度 \(clockText(currentSeconds)) / \(clockText(durationSeconds)) · 倍速 \(Double(playbackRate).formatted())×",
      "声音：\(isMuted ? "已静音" : "\(Int((volume * 100).rounded()))%") · 全屏：\(isFullscreen ? "是" : "否") · 弹幕：\(danmakuVisible ? "开启" : "关闭")（已载入 \(loadedBulletCount) 条）",
    ]
    if let model {
      if model.quality > 0 {
        let avail = model.availableQualities.map { qualityLabel(for: $0) }.joined(separator: " / ")
        lines.append("画质：\(qualityLabel(for: model.quality))" + (avail.isEmpty ? "" : "（可选：\(avail)）"))
      }
      if !model.captions.tracks.isEmpty {
        let names = model.captions.tracks.map(\.name).joined(separator: "、")
        lines.append("字幕轨：\(names)")
      }
    }
    if let pages = video.pages, pages.count > 1 {
      let curPage = pages.first(where: { $0.cid == cid })
      lines.append("分 P：共 \(pages.count) P" + (curPage.map { "（当前 P\($0.page): \($0.part)）" } ?? ""))
    }
    return lines.joined(separator: "\n")
  }

  /// Captures the current playback frame (supporting both mpv and AVPlayer) as a resized JPEG for Vision models.
  func captureCurrentFrameJPEG(maxSide: CGFloat = 1024, quality: CGFloat = 0.78) async throws -> Data {
    guard let model else { throw ServiceError("播放器已关闭，无法截帧") }
    if let mpv = model.engine as? MPVPlayer {
      guard mpv.playbackReady else { throw ServiceError("播放器尚未就绪，暂时无法截帧") }
      let tmp = FileManager.default.temporaryDirectory
        .appendingPathComponent("pili-agent-frame-\(UUID().uuidString).png")
      defer { try? FileManager.default.removeItem(at: tmp) }
      try await mpv.screenshot(to: tmp)
      return try await Task.detached(priority: .userInitiated) {
        try Self.downscaleToJPEG(fileURL: tmp, maxSide: maxSide, quality: quality)
      }.value
    }

    guard let avPlayer = model.engine.nativePlayer, let item = avPlayer.currentItem else {
      throw ServiceError("播放器尚未就绪，暂时无法截帧")
    }
    if (try? await item.asset.load(.hasProtectedContent)) == true {
      throw ServiceError("此视频受保护，不支持画面截帧")
    }
    let current = avPlayer.currentTime()
    let generator = AVAssetImageGenerator(asset: item.asset)
    generator.appliesPreferredTrackTransform = true
    generator.maximumSize = CGSize(width: maxSide, height: maxSide)
    generator.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 2)
    generator.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 2)
    let cgImage = try await generator.image(at: current).image
    let uiImage = UIImage(cgImage: cgImage)
    guard let jpeg = uiImage.jpegData(compressionQuality: quality) else {
      throw ServiceError("画面编码失败")
    }
    return jpeg
  }

  nonisolated private static func downscaleToJPEG(
    fileURL: URL, maxSide: CGFloat, quality: CGFloat
  ) throws -> Data {
    guard let source = CGImageSourceCreateWithURL(fileURL as CFURL, nil) else {
      throw ServiceError("未能读取截取的画面")
    }
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: Int(maxSide),
    ]
    guard let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
      throw ServiceError("未能缩放截取的画面")
    }
    let image = UIImage(cgImage: thumb)
    guard let jpeg = image.jpegData(compressionQuality: quality) else {
      throw ServiceError("画面编码失败")
    }
    return jpeg
  }

  /// Loads subtitle cues from the active `SubtitleSession` if already available, otherwise fetches from Bilibili.
  func loadSubtitles() async throws -> [SubtitleCue] {
    if let session = model?.captions {
      if let firstID = session.first, let entry = session.tracks.first(where: { $0.id == firstID }) {
        if let doc = try? await session.document(entry), !doc.cues.isEmpty {
          return doc.cues
        }
      }
      if let anyTrack = session.tracks.first {
        if let doc = try? await session.document(anyTrack), !doc.cues.isEmpty {
          return doc.cues
        }
      }
    }
    let resolvedCID = cid ?? video.cid ?? video.pages?.first?.cid
    guard let resolvedCID else { return [] }
    let tracks = try await BiliAPI.shared.subtitles(
      video.bvid, cid: resolvedCID, aid: video.aid, expectedAccount: accountID)
    guard let best = tracks.first else { return [] }
    return try await BiliAPI.shared.cues(best)
  }

  /// Reads danmaku bullets around a specific time, or densest highlights across the video.
  func sampleDanmaku(around seconds: Double?, windowSeconds: Double = 30, limit: Int = 50) -> [Bullet] {
    let all = model?.bullets ?? []
    guard !all.isEmpty else { return [] }
    if let target = seconds {
      let low = max(0, target - windowSeconds)
      let high = target + windowSeconds
      let inWindow = all.filter { $0.time >= low && $0.time <= high }
      let sorted = inWindow.sorted { ($0.weight ?? 0) > ($1.weight ?? 0) }
      return Array(sorted.prefix(limit)).sorted { $0.time < $1.time }
    }
    // Sample evenly across the video prioritizing higher-weight bullets.
    let sorted = all.sorted { ($0.weight ?? 0) > ($1.weight ?? 0) }
    return Array(sorted.prefix(limit)).sorted { $0.time < $1.time }
  }

  /// Injects AI-detected sponsor/intro/outro segments directly into the active player's sponsor timeline.
  @discardableResult
  func applySkipSegments(_ items: [AgentSkipSegmentItem]) -> Int {
    guard let model else { return 0 }
    let existingIDs = Set(model.sponsor.map(\.id))
    var added = 0
    for item in items {
      guard item.end > item.start, item.start >= 0 else { continue }
      let segID = "ai-\(item.id)"
      guard !existingIDs.contains(segID) else { continue }
      let category = SponsorCategory.all.contains(where: { $0.id == item.category }) ? item.category : "sponsor"
      let seg = SponsorSegment(
        category: category,
        actionType: category == "poi_highlight" ? "poi" : "skip",
        segment: [item.start, item.end],
        UUID: segID)
      if seg.valid {
        model.sponsor.append(seg)
        added += 1
      }
    }
    return added
  }
}

/// Pure helpers for formatting and searching subtitle cues without blowing up LLM context windows.
enum AgentSubtitleFormatting {
  static func formatTranscript(_ cues: [SubtitleCue], maxChars: Int = 9000) -> String {
    guard !cues.isEmpty else { return "（该视频没有可用字幕）" }
    let allLines = cues.map { "[\(clockText($0.from))] \($0.content)" }
    let joined = allLines.joined(separator: "\n")
    if joined.count <= maxChars { return joined }

    // Downsample evenly across the full timeline so start, middle, and ending are all represented.
    let estimatedLineLength = max(16, joined.count / max(1, allLines.count))
    let targetCount = max(24, maxChars / estimatedLineLength)
    let strideStep = max(1, allLines.count / targetCount)
    var sampled: [String] = []
    sampled.reserveCapacity(targetCount + 4)
    var totalChars = 0
    for i in Swift.stride(from: 0, to: allLines.count, by: strideStep) {
      let line = allLines[i]
      if totalChars + line.count + 1 > maxChars { break }
      sampled.append(line)
      totalChars += line.count + 1
    }
    if let last = allLines.last, sampled.last != last, totalChars + last.count + 1 <= maxChars + 120 {
      sampled.append(last)
    }
    return "（共 \(cues.count) 条字幕，以下按时间轴均匀采样 \(sampled.count) 条；如需某段完整原文请调用 range/around 模式）\n"
      + sampled.joined(separator: "\n")
  }

  static func formatWindow(_ cues: [SubtitleCue], start: Double, end: Double, maxChars: Int = 7000) -> String {
    let slice = cues.filter { $0.to >= start && $0.from <= end }
    guard !slice.isEmpty else {
      return "（\(clockText(start))–\(clockText(end)) 时间段内没有字幕）"
    }
    var out = ""
    for cue in slice {
      let line = "[\(clockText(cue.from))] \(cue.content)\n"
      if out.count + line.count > maxChars {
        out += "…（已截断，剩余字幕可缩小时间范围读取）"
        break
      }
      out += line
    }
    return out.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  static func search(_ cues: [SubtitleCue], query: String, limit: Int = 25) -> String {
    let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !q.isEmpty else { return "搜索关键词不能为空" }
    let lower = q.lowercased()
    var hits: [String] = []
    for (idx, cue) in cues.enumerated() where cue.content.lowercased().contains(lower) {
      let prev = idx > 0 ? cues[idx - 1].content : ""
      let next = idx + 1 < cues.count ? cues[idx + 1].content : ""
      let context = [prev, cue.content, next].filter { !$0.isEmpty }.joined(separator: " / ")
      hits.append("[\(clockText(cue.from))] \(context)")
      if hits.count >= limit { break }
    }
    if hits.isEmpty { return "字幕中未找到包含「\(q)」的内容" }
    return "找到 \(hits.count) 处匹配：\n" + hits.joined(separator: "\n")
  }
}
