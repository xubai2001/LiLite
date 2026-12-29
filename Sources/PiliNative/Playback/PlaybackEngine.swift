import AVFoundation
import Combine
import SwiftUI

enum PlaybackEngineKind: String, CaseIterable {
  case mpv
  case avplayer
  static let key = "player.engine"
  static var selected: Self { Self(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .mpv }
  var title: String { self == .mpv ? "mpv" : "AVPlayer" }
}

/// Shared transport and clock contract. System-only surfaces unwrap AVPlayer at their boundary.
@MainActor protocol PlaybackEngine: AnyObject {
  var engineKind: PlaybackEngineKind { get }
  var playbackItem: AnyObject? { get }
  var playbackDuration: Double { get }
  var playbackSize: CGSize { get }
  var playbackReady: Bool { get }
  var hasRenderedVideoFrame: Bool { get }
  var firstFramePublisher: AnyPublisher<Bool, Never> { get }
  var playbackBuffers: [ClosedRange<Double>] { get }
  var itemPublisher: AnyPublisher<AnyObject?, Never> { get }
  var statePublisher: AnyPublisher<Void, Never> { get }
  var rate: Float { get set }
  var defaultRate: Float { get set }
  var presentationVolume: Float { get set }
  var isMuted: Bool { get set }
  var isExternalPlaybackActive: Bool { get }
  var timeControlStatus: AVPlayer.TimeControlStatus { get }
  func currentTime() -> CMTime
  func play()
  func pause()
  func playImmediately(atRate rate: Float)
  func seek(to time: CMTime, toleranceBefore: CMTime, toleranceAfter: CMTime, completionHandler: @escaping (Bool) -> Void)
  func addPeriodicTimeObserver(forInterval interval: CMTime, queue: DispatchQueue?, using block: @escaping (CMTime) -> Void) -> Any
  func removeTimeObserver(_ observer: Any)
}

/// Bridges AVPlayerViewController.isReadyForDisplay to PlayerModel without coupling view signatures.
@MainActor final class VideoFrameReadiness {
  static let shared = VideoFrameReadiness()
  private final class Entry {
    weak var item: AnyObject?
    let subject = CurrentValueSubject<Bool, Never>(false)
  }
  private var entries = NSMapTable<AnyObject, Entry>.weakToStrongObjects()
  private func entry(for player: AnyObject) -> Entry {
    if let existing = entries.object(forKey: player) { return existing }
    let created = Entry()
    entries.setObject(created, forKey: player)
    return created
  }
  func isReady(for player: AnyObject, item: AnyObject?) -> Bool {
    guard let item, let e = entries.object(forKey: player), e.item === item else { return false }
    return e.subject.value
  }
  func publisher(for player: AnyObject) -> AnyPublisher<Bool, Never> {
    entry(for: player).subject.eraseToAnyPublisher()
  }
  func update(ready: Bool, for player: AnyObject?, item: AnyObject?) {
    guard let player else { return }
    let e = entry(for: player)
    if let item {
      let sameItem = e.item === item
      e.item = item
      let next = ready && item != nil
      if !sameItem || e.subject.value != next {
        e.subject.send(next)
      }
    } else if e.item != nil || e.subject.value {
      e.item = nil
      e.subject.send(false)
    }
  }
}

extension PlaybackEngine {
  var supportsSystemVideo: Bool { engineKind == .avplayer }
  var nativePlayer: AVPlayer? { self as? AVPlayer }
  var hasRenderedVideoFrame: Bool { false }
  var firstFramePublisher: AnyPublisher<Bool, Never> { Just(false).eraseToAnyPublisher() }
  func seek(to time: CMTime) {
    seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero) { _ in }
  }
  func seek(to time: CMTime, toleranceBefore: CMTime, toleranceAfter: CMTime) {
    seek(to: time, toleranceBefore: toleranceBefore, toleranceAfter: toleranceAfter) { _ in }
  }
  func seek(to time: CMTime, toleranceBefore: CMTime, toleranceAfter: CMTime) async -> Bool {
    await withCheckedContinuation { continuation in
      seek(to: time, toleranceBefore: toleranceBefore, toleranceAfter: toleranceAfter) {
        continuation.resume(returning: $0)
      }
    }
  }
}

extension AVPlayer: PlaybackEngine {
  var engineKind: PlaybackEngineKind { .avplayer }
  var playbackItem: AnyObject? { currentItem }
  var playbackDuration: Double { currentItem?.duration.seconds ?? 0 }
  var playbackSize: CGSize { currentItem?.presentationSize ?? .zero }
  var playbackReady: Bool { currentItem?.status == .readyToPlay }
  var hasRenderedVideoFrame: Bool { VideoFrameReadiness.shared.isReady(for: self, item: currentItem) }
  var firstFramePublisher: AnyPublisher<Bool, Never> { VideoFrameReadiness.shared.publisher(for: self) }
  var playbackBuffers: [ClosedRange<Double>] {
    (currentItem?.loadedTimeRanges ?? []).compactMap {
      let range = $0.timeRangeValue
      let start = range.start.seconds
      let end = range.end.seconds
      return start.isFinite && end.isFinite && end > max(0, start) ? max(0, start)...end : nil
    }
  }
  var itemPublisher: AnyPublisher<AnyObject?, Never> {
    publisher(for: \.currentItem).map { $0 as AnyObject? }.eraseToAnyPublisher()
  }
  var statePublisher: AnyPublisher<Void, Never> {
    Publishers.MergeMany([
      publisher(for: \.rate).map { _ in () }.eraseToAnyPublisher(),
      publisher(for: \.defaultRate).map { _ in () }.eraseToAnyPublisher(),
      publisher(for: \.timeControlStatus).map { _ in () }.eraseToAnyPublisher(),
      publisher(for: \.isExternalPlaybackActive).map { _ in () }.eraseToAnyPublisher(),
    ]).eraseToAnyPublisher()
  }
}

struct PlaybackEnginePicker: View {
  @AppStorage(PlaybackEngineKind.key) private var selected = PlaybackEngineKind.mpv.rawValue
  var body: some View {
    Picker("播放器内核", selection: $selected) {
      ForEach(PlaybackEngineKind.allCases, id: \.self) { Text($0.title).tag($0.rawValue) }
    }
  }
}

/// One checked row per engine with what it is for under the name, as the original's choice lists.
struct PlaybackEngineSettings: View {
  @AppStorage(PlaybackEngineKind.key) private var selected = PlaybackEngineKind.mpv.rawValue
  var body: some View {
    List {
      Section {
        ForEach(PlaybackEngineKind.allCases, id: \.self) { kind in
          Button {
            TouchFeedback.light()
            selected = kind.rawValue
          } label: {
            HStack(spacing: 12) {
              SettingsRowLabel(title: kind.title, symbol: kind == .mpv ? "film.stack" : "play.rectangle", color: kind == .mpv ? .purple : .blue)
              Spacer(minLength: 8)
              if selected == kind.rawValue {
                Image(systemName: "checkmark").font(.body.weight(.semibold)).foregroundStyle(.tint)
              }
            }.contentShape(Rectangle())
          }.buttonStyle(.plain)
        }
      } footer: {
        Text("mpv 与原版同款内核，支持更多解码格式与倍速；AVPlayer 为系统播放器，另支持隔空播放。两种内核均支持画中画与投屏，重新进入视频后生效。")
      }
    }.navigationTitle("播放器内核")
  }
}
