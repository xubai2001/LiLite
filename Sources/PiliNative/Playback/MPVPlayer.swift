import AVFoundation
import Combine
import UIKit

@MainActor final class MPVPlayer: NSObject, PlaybackEngine {
  final class Item: NSObject {
    let generation = UUID()
    let url: String
    init(url: String) { self.url = url }
  }
  let core: MPVCore
  let renderer: MPVRenderer
  let engineKind = PlaybackEngineKind.mpv
  private(set) var currentItem: Item?
  private var state = MPVSnapshot()
  private let items = CurrentValueSubject<AnyObject?, Never>(nil)
  private let changes = PassthroughSubject<Void, Never>()
  private let firstFrameSubject = CurrentValueSubject<Bool, Never>(false)
  private(set) var hasRenderedVideoFrame = false
  private var normalSpeed: Float = 1
  private var volume: Float = 1
  private var muted = false
  private var ended = false
  private var request: (video: String, audio: String?, reference: URL, volume: AudioMeasurements?)?
  private var interruptions: PlaybackSessionEvents?
  private var interruptedItem: Item?
  private var resumeRate: Float = 0
  private var backgroundItem: Item?
  private var backgroundRate: Float = 0
  private var notifications: [NSObjectProtocol] = []
  private var picture: MPVPiPSession?
  private var preferredHardware = "videotoolbox"
  private var activeHardware = "videotoolbox"
  private var renderRecoveryStep = 0
  private var lastRenderRecoveryHost = -Double.infinity
  private var clearedShadersForRecovery = false
  private var backgrounded = false
  private var usedSoftwarePiPInBackground = false
  private var disabledVideoInBackground = false
  private static weak var activeForegroundPlayer: MPVPlayer?
  private var frameWatchdogTask: Task<Void, Never>?
  private var frameStallRecoveryStage = 0
  private var lastStallReloadHost = -Double.infinity
  private var suspendBgTask: UIBackgroundTaskIdentifier = .invalid
  var backgroundOverride: Bool?
  var audioOnly = false { didSet { updateVideoTrack() } }
  var onUpdate: (() -> Void)?
  var onEnd: (() -> Void)?
  var onFailure: ((String) -> Void)?
  var onStalledVideoReload: (() -> Void)?
  var backgroundPlaybackAllowed: Bool { backgroundOverride ?? UserDefaults.standard.bool(forKey: VideoTransport.backgroundKey) }
  var continuesInBackground: Bool { picture?.keepsVideo == true || backgroundPlaybackAllowed }
  var playbackItem: AnyObject? { currentItem }
  var playbackDuration: Double { state.duration }
  var playbackSize: CGSize { CGSize(width: Int(state.width), height: Int(state.height)) }
  var playbackReady: Bool { state.loaded && state.failure == nil && currentItem != nil }
  var firstFramePublisher: AnyPublisher<Bool, Never> { firstFrameSubject.eraseToAnyPublisher() }
  var playbackBuffers: [ClosedRange<Double>] {
    state.cacheEnd > state.position ? [state.position...state.cacheEnd] : []
  }
  var itemPublisher: AnyPublisher<AnyObject?, Never> { items.eraseToAnyPublisher() }
  var statePublisher: AnyPublisher<Void, Never> { changes.eraseToAnyPublisher() }
  var defaultRate: Float {
    get { normalSpeed }
    set {
      guard newValue.isFinite, newValue > 0, newValue <= 100 else { return }
      normalSpeed = newValue
      setSpeed(newValue)
    }
  }
  var rate: Float {
    get { state.paused || state.ended ? 0 : Float(state.speed) }
    set {
      if newValue == 0 { pause() }
      else if newValue.isFinite, newValue > 0, newValue <= 100 { setSpeed(newValue) }
    }
  }
  var presentationVolume: Float {
    get { volume }
    set {
      guard newValue.isFinite else { return }
      volume = min(1, max(0, newValue))
      core.set("volume", String(volume * 100))
    }
  }
  var isMuted: Bool {
    get { muted }
    set { muted = newValue; core.set("mute", newValue ? "yes" : "no") }
  }
  var isExternalPlaybackActive: Bool { false }
  var timeControlStatus: AVPlayer.TimeControlStatus {
    state.paused || state.ended ? .paused : state.buffering || !state.loaded ? .waitingToPlayAtSpecifiedRate : .playing
  }
  override init() {
    let client = MPVCore()
    core = client
    let inBackground = UIApplication.shared.applicationState == .background
    renderer = MPVRenderer(core: client, active: !inBackground)
    super.init()
    backgrounded = inBackground
    client.observe { [weak self] value in self?.receive(value) }
    client.observeRenderRecovery { [weak self] gen, recovery in
      self?.recoverRender(generation: gen, recovery: recovery)
    }
    renderer.onFirstFrameRendered = { [weak self] gen in
      guard let self, self.currentItem?.generation == gen, !self.hasRenderedVideoFrame else { return }
      self.hasRenderedVideoFrame = true
      self.firstFrameSubject.send(true)
      self.changes.send()
    }
    interruptions = PlaybackSessionEvents { [weak self] signal in self?.interruption(signal) }
    let observed = [
      UIApplication.willResignActiveNotification,
      UIApplication.didEnterBackgroundNotification,
      UIApplication.willEnterForegroundNotification,
      UIApplication.didBecomeActiveNotification,
    ]
    for name in observed {
      notifications.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
        MainActor.assumeIsolated {
          guard let self else { return }
          if note.name == UIApplication.willResignActiveNotification {
            // Foreground-inactive (Control Center, Notification Center, screenshot capture, alerts):
            // OpenGL ES remains permitted while visible on screen. Never tear down GL or disable vid
            // here, so video never freezes or black-screens when dismissing system overlays.
            self.picture?.willResignActive()
          } else if note.name == UIApplication.didEnterBackgroundNotification {
            self.enterBackgroundIfNeeded()
          } else if note.name == UIApplication.willEnterForegroundNotification {
            self.restoreFromBackgroundIfNeeded()
          } else if note.name == UIApplication.didBecomeActiveNotification {
            self.restoreFromBackgroundIfNeeded()
            self.picture?.didBecomeActive()
            PlaybackSleepTimer.shared.check()
            let item = self.backgroundItem
            let speed = self.backgroundRate
            self.backgroundItem = nil
            self.backgroundRate = 0
            if let item, item === self.currentItem, speed > 0, self.rate == 0,
              !ListenQueue.shared.playing, !ListenQueue.shared.loading { self.playImmediately(atRate: speed) }
          }
        }
      })
    }
  }
  private func endSuspendBackgroundTask() {
    guard suspendBgTask != .invalid else { return }
    let id = suspendBgTask
    suspendBgTask = .invalid
    UIApplication.shared.endBackgroundTask(id)
  }
  private func enterBackgroundIfNeeded() {
    guard !backgrounded else { return }
    backgrounded = true
    cancelFrameWatchdog()
    picture?.didEnterBackground()
    endSuspendBackgroundTask()
    suspendBgTask = UIApplication.shared.beginBackgroundTask(withName: "pili.mpv.suspend") { [weak self] in
      Task { @MainActor in self?.endSuspendBackgroundTask() }
    }
    let hasActiveItem = currentItem != nil
    let needsSoftwarePiP = hasActiveItem && !audioOnly && picture?.keepsVideo == true
    usedSoftwarePiPInBackground = needsSoftwarePiP
    let done = renderer.setSuspended(true, softwarePiP: needsSoftwarePiP, wait: true)
    done.notify(queue: .main) { [weak self] in
      MainActor.assumeIsolated { self?.endSuspendBackgroundTask() }
    }
    guard hasActiveItem else { return }
    if needsSoftwarePiP {
      disabledVideoInBackground = false
      let position = currentTime().seconds
      let host = ProcessInfo.processInfo.systemUptime
      let rate = timeControlStatus == .playing ? Double(self.rate) : 0
      core.rebindVideo(
        hardware: activeHardware == "no" ? "no" : "videotoolbox-copy",
        enabled: true,
        position: position, rate: rate, host: host, after: done)
      refreshBackgroundPolicy()
    } else {
      // Non-PiP background: GL context/shaders stay warm (just blocked after glFinish), while
      // `vid=no` always releases the hardware VTDecompressionSession — even when paused. Holding
      // an idle VideoToolbox session across background while other apps use the GPU/media engine
      // invalidates the session (-12903) and freezes video frames permanently on resume.
      refreshBackgroundPolicy(allowPause: true, touchVideoTrack: false)
      if !audioOnly {
        disabledVideoInBackground = true
        core.set("vid", "no")
      } else {
        disabledVideoInBackground = false
      }
    }
  }
  /// Upgrades an already-backgrounded non-PiP player to software PiP if AVKit starts PiP late.
  func ensureBackgroundPiPRenderer() {
    guard backgrounded, !usedSoftwarePiPInBackground, currentItem != nil, !audioOnly else { return }
    usedSoftwarePiPInBackground = true
    disabledVideoInBackground = false
    let position = currentTime().seconds
    let host = ProcessInfo.processInfo.systemUptime
    let rate = timeControlStatus == .playing ? Double(self.rate) : 0
    let done = renderer.setSuspended(true, softwarePiP: true, wait: false)
    core.rebindVideo(
      hardware: activeHardware == "no" ? "no" : "videotoolbox-copy",
      enabled: true,
      position: position, rate: rate, host: host, after: done)
  }
  private func restoreFromBackgroundIfNeeded() {
    guard backgrounded else { return }
    backgrounded = false
    endSuspendBackgroundTask()
    let wasPiP = usedSoftwarePiPInBackground
    let hadDisabledVideo = disabledVideoInBackground
    usedSoftwarePiPInBackground = false
    disabledVideoInBackground = false
    let hasActiveItem = currentItem != nil
    let ready = renderer.setSuspended(false)
    guard hasActiveItem else { return }
    if wasPiP {
      // Returning from software PiP: rebind HW decoder and align video track cleanly.
      let position = currentTime().seconds
      let host = ProcessInfo.processInfo.systemUptime
      let rate = timeControlStatus == .playing ? Double(self.rate) : 0
      core.rebindVideo(
        hardware: activeHardware, enabled: !audioOnly,
        position: position, rate: rate, host: host, after: ready)
      if rate > 0 { armFrameWatchdog() }
    } else if hadDisabledVideo && !audioOnly {
      let position = currentTime().seconds
      let host = ProcessInfo.processInfo.systemUptime
      if timeControlStatus == .playing {
        // Returning from background audio: mpv 0.41's mp_switch_track_n natively seeks only the
        // video demuxer to the live audio clock on `vid=auto` without stalling audio.
        core.set("vid", "auto")
        armFrameWatchdog()
      } else {
        // Returning while paused: rebind video at the paused position so a fresh VideoToolbox
        // decoder session and keyframe are ready the moment the user double-taps to play.
        core.rebindVideo(
          hardware: activeHardware, enabled: true,
          position: position, rate: 0, host: host, after: ready)
      }
    }
  }
  deinit {
    let pip = picture
    let bg = suspendBgTask
    if pip != nil || bg != .invalid {
      Task { @MainActor in
        pip?.invalidate()
        if bg != .invalid { UIApplication.shared.endBackgroundTask(bg) }
      }
    }
    for token in notifications { NotificationCenter.default.removeObserver(token) }
    let client = core
    // Abort mpv's network I/O immediately BEFORE waiting on GL context teardown so exiting
    // during a slow/stalled stream or seek never blocks for the full network timeout.
    client.abortPlayback()
    client.stop()
    renderer.close { client.shutdown() }
  }
  private func claimForegroundPlayback() {
    if let previous = Self.activeForegroundPlayer, previous !== self, !InAppMiniPlayer.shared.owns(previous) {
      if previous.timeControlStatus != .paused {
        previous.pause()
      }
    }
    Self.activeForegroundPlayer = self
  }
  private func receive(_ next: MPVSnapshot) {
    guard let item = currentItem, next.generation == item.generation else { return }
    let priorFailure = state.failure
    let becameReadyPlaying = (!state.loaded || state.paused || state.buffering)
      && next.loaded && !next.paused && !next.buffering && !next.ended
    let changed = state.paused != next.paused || state.speed != next.speed
      || state.buffering != next.buffering || state.loaded != next.loaded || state.ended != next.ended
      || state.width != next.width || state.height != next.height || priorFailure != next.failure
      || abs(state.duration - next.duration) > 0.5
    state = next
    if becameReadyPlaying && !backgrounded && !audioOnly && frameWatchdogTask == nil {
      armFrameWatchdog()
    }
    if changed { changes.send() }
    onUpdate?()
    if let failure = next.failure, priorFailure != failure { onFailure?(failure) }
    if next.ended && !ended { ended = true; onEnd?() }
    if !next.ended { ended = false }
  }
  private func recoverRender(generation: UUID, recovery: MPVCore.RenderRecovery) {
    guard let item = currentItem, item.generation == generation, !audioOnly else { return }
    guard !backgrounded || usedSoftwarePiPInBackground else { return }
    let now = ProcessInfo.processInfo.systemUptime
    guard now - lastRenderRecoveryHost >= 1.0 else { return }
    let position = currentTime().seconds
    let currentRate: Double = timeControlStatus == .playing ? Double(self.rate) : 0
    let targetHardware: String
    let extraOptions: [String: String]
    if recovery == .shader && !clearedShadersForRecovery {
      clearedShadersForRecovery = true
      targetHardware = backgrounded && usedSoftwarePiPInBackground && activeHardware != "no"
        ? "videotoolbox-copy" : activeHardware
      extraOptions = ["glsl-shaders": ""]
    } else if activeHardware == "videotoolbox", renderRecoveryStep < 1 {
      renderRecoveryStep = 1
      activeHardware = "videotoolbox-copy"
      targetHardware = activeHardware
      extraOptions = [:]
    } else if activeHardware != "no", renderRecoveryStep < 2 {
      renderRecoveryStep = 2
      activeHardware = "no"
      targetHardware = "no"
      extraOptions = [:]
    } else if renderRecoveryStep < 3 {
      renderRecoveryStep = 3
      activeHardware = "no"
      targetHardware = "no"
      extraOptions = ["vf": "format=nv12", "glsl-shaders": ""]
    } else {
      return
    }
    lastRenderRecoveryHost = now
    let ready = renderer.resetContext()
    core.rebindVideo(
      hardware: targetHardware, enabled: true,
      position: position, rate: currentRate, host: now,
      extraOptions: extraOptions, after: ready)
  }
  private func cancelFrameWatchdog() {
    frameWatchdogTask?.cancel()
    frameWatchdogTask = nil
  }
  private func armFrameWatchdog() {
    cancelFrameWatchdog()
    guard let item = currentItem, !audioOnly, !backgrounded else { return }
    let generation = item.generation
    frameWatchdogTask = Task { @MainActor [weak self] in
      guard let self else { return }
      try? await Task.sleep(for: .milliseconds(350))
      guard !Task.isCancelled, self.currentItem?.generation == generation,
        !self.audioOnly, !self.backgrounded, self.timeControlStatus == .playing
      else { return }
      let anchorPos = self.currentTime().seconds
      let anchorFrames = self.renderer.presentedFrameCount
      try? await Task.sleep(for: .milliseconds(900))
      guard !Task.isCancelled, self.currentItem?.generation == generation,
        !self.audioOnly, !self.backgrounded, self.timeControlStatus == .playing,
        self.playbackReady, !self.state.buffering
      else { return }
      let nowPos = self.currentTime().seconds
      let nowFrames = self.renderer.presentedFrameCount
      if nowFrames != anchorFrames {
        self.frameStallRecoveryStage = 0
        return
      }
      // Audio & danmaku clock advanced while zero new video frames presented -> frozen or black video.
      guard nowPos - anchorPos >= 0.55 else { return }
      self.recoverFrozenVideoFrames(generation: generation)
    }
  }
  private func recoverFrozenVideoFrames(generation: UUID) {
    guard let item = currentItem, item.generation == generation, !audioOnly, !backgrounded else { return }
    let now = ProcessInfo.processInfo.systemUptime
    let position = currentTime().seconds
    let currentRate = timeControlStatus == .playing ? Double(self.rate) : 0
    if frameStallRecoveryStage == 0 {
      frameStallRecoveryStage = 1
      let ready = renderer.resetContext()
      core.rebindVideo(
        hardware: activeHardware, enabled: true,
        position: position, rate: currentRate, host: now, after: ready)
      armFrameWatchdog()
    } else if frameStallRecoveryStage == 1 && activeHardware != "no" {
      frameStallRecoveryStage = 2
      activeHardware = activeHardware == "videotoolbox" ? "videotoolbox-copy" : "no"
      let ready = renderer.resetContext()
      core.rebindVideo(
        hardware: activeHardware, enabled: true,
        position: position, rate: currentRate, host: now, after: ready)
      armFrameWatchdog()
    } else if now - lastStallReloadHost >= 6.0 {
      frameStallRecoveryStage = 3
      lastStallReloadHost = now
      onStalledVideoReload?()
    }
  }
  func load(video: String, audio: String?, reference: URL, start: Double, autoplay: Bool,
            volume: AudioMeasurements? = nil) {
    renderer.setPageReleased(false)
    cancelFrameWatchdog()
    frameStallRecoveryStage = 0
    request = (video, audio, reference, volume)
    cancelInterruption()
    currentItem = Item(url: video)
    guard let item = currentItem else { return }
    state = MPVSnapshot(generation: item.generation)
    state.speed = Double(normalSpeed)
    state.paused = !autoplay
    ended = false
    hasRenderedVideoFrame = false
    firstFrameSubject.send(false)
    disabledVideoInBackground = false
    renderRecoveryStep = 0
    lastRenderRecoveryHost = -Double.infinity
    clearedShadersForRecovery = false
    items.send(item)
    let defaults = UserDefaults.standard
    let hardware = defaults.object(forKey: DecoderPreference.enabledKey) as? Bool ?? true
    let choices = DecoderPreference.choices(defaults.string(forKey: DecoderPreference.listKey) ?? "auto") ?? ["auto"]
    let copy = choices.first.map { $0.contains("copy") } ?? false
    let soft = choices.first == "no"
    preferredHardware = !hardware || soft ? "no" : copy ? "videotoolbox-copy" : "videotoolbox"
    activeHardware = preferredHardware
    let buffer = MediaBufferPolicy.current(live: false)
    let stored = defaults.object(forKey: VideoTransport.bufferKey) as? Double ?? 20
    // Keep cache-secs generous and hysteresis short so 1080P60/4K streams stay continuously
    // topped up instead of draining to stall before refilling.
    let seconds = (stored.isFinite ? max(4, min(3600, stored)) : 20) * Double(max(0.5, normalSpeed))
    let hysteresis = min(4.0, seconds / 4.0)
    let sync = PresentationMode.current
    let filters = AudioFilterChoice.current(volume)
    let hwdec: String = backgrounded && usedSoftwarePiPInBackground && activeHardware != "no"
      ? "videotoolbox-copy" : activeHardware
    let maxBytes = max(4 * 1024 * 1024, buffer)
    let backBytes = max(4 * 1024 * 1024, min(buffer, 16 * 1024 * 1024))
    // Default "system" sync uses audio clock so un-paced GL draws never trigger audio-resample
    // drift on 120Hz ProMotion displays; explicit display-resample modes supply display-fps-override.
    let videoSync: String = sync == .system ? PresentationMode.audio.rawValue : sync.rawValue
    let screenHz = Int(max(60, (UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first?.screen.maximumFramesPerSecond) ?? 60))
    let af: String = filters.isEmpty ? "" : "lavfi=[\(filters)]"
    let options: [String: String] = [
      "vid": audioOnly ? "no" : "auto",
      "hwdec": hwdec,
      "vf": "",
      "sws-fast": "yes",
      "sws-scaler": "bilinear",
      "cache": "yes",
      "cache-secs": String(format: "%.3f", seconds),
      "demuxer-hysteresis-secs": String(format: "%.3f", hysteresis),
      "demuxer-max-bytes": String(maxBytes),
      "demuxer-max-back-bytes": String(backBytes),
      "speed": String(normalSpeed),
      "video-sync": videoSync,
      "display-fps-override": String(screenHz),
      "autosync": String(PresentationMode.smoothing),
      "af": af,
    ]
    if autoplay { claimForegroundPlayback() }
    activateAudio()
    let ready = renderer.prepareForLoad()
    core.load(video, audio: audio, reference: reference.absoluteString, start: start,
      paused: !autoplay, generation: item.generation, options: options, after: ready)
    updateVideoTrack()
    if autoplay {
      didPlay()
      armFrameWatchdog()
    }
    changes.send()
  }
  func refreshSound(_ volume: AudioMeasurements?) {
    let filters = AudioFilterChoice.current(volume)
    core.set("af", filters.isEmpty ? "" : "lavfi=[\(filters)]")
  }
  func currentTime() -> CMTime {
    let elapsed = timeControlStatus == .playing ? min(0.25, max(0, ProcessInfo.processInfo.systemUptime - state.positionHost)) : 0
    return CMTime(seconds: min(state.duration > 0 ? state.duration : .greatestFiniteMagnitude,
      state.position + elapsed * state.speed), preferredTimescale: 600_000)
  }
  func previewCopy() -> MPVPlayer? {
    guard let request else { return nil }
    let copy = MPVPlayer()
    copy.load(video: request.video, audio: request.audio, reference: request.reference, start: 0,
      autoplay: false, volume: request.volume)
    return copy
  }
  private func setSpeed(_ value: Float) {
    state.speed = Double(value)
    core.set("speed", String(value))
    changes.send()
  }
  private static let audioSessionQueue = DispatchQueue(label: "pili.audio.session", qos: .userInitiated)
  private func activateAudio() {
    Self.audioSessionQueue.async {
      try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
      try? AVAudioSession.sharedInstance().setActive(true)
    }
  }
  private func didPlay() {
    ListenQueue.shared.yieldPlaybackToVideo()
    if let item = currentItem { PlaybackSleepTimer.shared.beganVideo(self, item: item) }
  }
  func play() {
    guard currentItem != nil else { return }
    cancelInterruption()
    claimForegroundPlayback()
    activateAudio()
    if state.ended { seek(to: .zero) }
    state.paused = false
    setSpeed(normalSpeed)
    core.set("pause", "no")
    didPlay()
    armFrameWatchdog()
    changes.send()
  }
  func pause() {
    cancelInterruption()
    cancelFrameWatchdog()
    state.paused = true
    core.set("pause", "yes")
    changes.send()
  }
  func playImmediately(atRate speed: Float) { play(); setSpeed(speed) }
  func stop() {
    cancelInterruption()
    cancelFrameWatchdog()
    frameStallRecoveryStage = 0
    core.stop()
    currentItem = nil
    state = MPVSnapshot()
    hasRenderedVideoFrame = false
    firstFrameSubject.send(false)
    disabledVideoInBackground = false
    renderRecoveryStep = 0
    lastRenderRecoveryHost = -Double.infinity
    clearedShadersForRecovery = false
    picture?.stopPlayback()
    items.send(nil)
    changes.send()
  }
  func seek(to time: CMTime, toleranceBefore: CMTime, toleranceAfter: CMTime, completionHandler: @escaping (Bool) -> Void) {
    guard time.isNumeric, time.seconds.isFinite, let item = currentItem else { completionHandler(false); return }
    let target = min(state.duration > 0 ? state.duration : .greatestFiniteMagnitude, max(0, time.seconds))
    state.position = target
    state.positionHost = ProcessInfo.processInfo.systemUptime
    state.ended = false
    ended = false
    core.seek(target) { [weak self, weak item] ok in
      guard let self, let item, self.currentItem === item else { completionHandler(false); return }
      NotificationCenter.default.post(name: .piliEngineTimeJumped, object: item)
      if self.timeControlStatus == .playing { self.armFrameWatchdog() }
      completionHandler(ok)
    }
    changes.send()
  }
  private final class ClockToken {
    var timer: Timer?
    deinit { timer?.invalidate() }
  }
  func addPeriodicTimeObserver(forInterval interval: CMTime, queue: DispatchQueue?, using block: @escaping (CMTime) -> Void) -> Any {
    let token = ClockToken()
    let timer = Timer(timeInterval: max(0.05, interval.seconds), repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { if let self { block(self.currentTime()) } }
    }
    token.timer = timer
    RunLoop.main.add(timer, forMode: .common)
    return token
  }
  func removeTimeObserver(_ observer: Any) { (observer as? ClockToken)?.timer?.invalidate() }
  func cancelInterruption() {
    interruptedItem = nil
    resumeRate = 0
    backgroundItem = nil
    backgroundRate = 0
  }
  private func interruption(_ signal: PlaybackSessionEvents.Signal) {
    switch signal {
    case .systemInterruption:
      let item = currentItem
      let speed = rate
      pause()
      if speed > 0 { interruptedItem = item; resumeRate = speed }
    case .outputLost: pause()
    case .appInactive: break
    case .recommendation(let allowed):
      let item = interruptedItem
      let speed = resumeRate
      cancelInterruption()
      if allowed, let item, item === currentItem, speed > 0,
        UIApplication.shared.applicationState != .background || continuesInBackground {
        playImmediately(atRate: speed)
      }
    }
  }
  func preparePiP(in window: UIWindow) {
    if picture == nil { picture = MPVPiPSession(player: self) }
    picture?.attach(to: window)
  }
  func refreshBackgroundPolicy(allowPause: Bool = true, touchVideoTrack: Bool = true) {
    if allowPause, UIApplication.shared.applicationState == .background, !continuesInBackground, rate > 0 {
      let item = currentItem
      let speed = rate
      pause()
      if UserDefaults.standard.bool(forKey: InterfaceInteraction.pauseWhenBackground) {
        backgroundItem = item
        backgroundRate = speed
      }
    }
    if touchVideoTrack { updateVideoTrack() }
  }
  private func updateVideoTrack() {
    core.set("vid", audioOnly || (backgrounded && picture?.keepsVideo != true) ? "no" : "auto")
  }
  func screenshot(to url: URL) async throws {
    let item = currentItem
    guard playbackReady else { throw ServiceError("请等待播放器就绪") }
    try await core.command(["screenshot-to-file", url.path, "video"])
    guard item === currentItem else { throw ServiceError("视频已切换") }
  }
}

extension Notification.Name {
  static let piliEngineTimeJumped = Notification.Name("PiliNative.engineTimeJumped")
}
