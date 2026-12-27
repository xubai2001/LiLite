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

  init(
    video: Video,
    cid: Int64?,
    model: PlayerModel,
    accountID: String?,
    seek: @escaping @MainActor (Double) -> Void
  ) {
    self.video = video
    self.cid = cid
    self.model = model
    self.accountID = accountID
    self.seekAction = seek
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
