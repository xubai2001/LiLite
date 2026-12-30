import CMPV
import Foundation

struct MPVSnapshot {
  var generation = UUID()
  var position = 0.0
  var positionHost = ProcessInfo.processInfo.systemUptime
  var duration = 0.0
  var speed = 1.0
  var paused = true
  var buffering = false
  var cacheEnd = 0.0
  var width: Int64 = 0
  var height: Int64 = 0
  var loaded = false
  var voConfigured = false
  var ended = false
  var failure: String?
}

/// All client commands and event reads run here. Rendering has its own GL queue.
/// The mailbox holds one snapshot, so a busy main thread never accumulates progress callbacks.
final class MPVCore: @unchecked Sendable {
  enum RenderRecovery: Sendable {
    case hardwareDecode
    case shader
  }
  private var handle: OpaquePointer?
  private let handleLock = NSLock()
  private var liveHandle: OpaquePointer?
  private var renderableGeneration: UUID?
  private let initialization = DispatchGroup()
  private let queue = DispatchQueue(label: "pili.mpv.client", qos: .userInitiated)
  private var wakeupSource: DispatchSourceUserDataAdd?
  private let mailboxLock = NSLock()
  private var mailbox: MPVSnapshot?
  private var deliveryQueued = false
  private var receiver: ((MPVSnapshot) -> Void)?
  private var renderRecoveryReceiver: ((UUID, RenderRecovery) -> Void)?
  private var snapshot = MPVSnapshot()
  private var stopped = false
  private var active = false
  private var deferredPublishScheduled = false
  private var startupError: String?
  private var lastPublish = -Double.infinity
  private var entryID: Int64 = -1
  private var needsExternalAudio = false
  private var seeks: [(Bool) -> Void] = []
  private var seekID = UUID()
  private var seekSeq: UInt64 = 0
  private var seekTarget: Double?

  init() {
    let source = DispatchSource.makeUserDataAddSource(queue: queue)
    source.setEventHandler { [weak self] in self?.poll() }
    wakeupSource = source
    source.resume()
    queue.async(group: initialization) { [self] in initialize() }
  }
  /// Only the renderer needs the handle outside the client queue. Its first draw can
  /// wait here without blocking navigation or delaying commands already queued by load().
  func renderHandle() -> OpaquePointer? {
    initialization.wait()
    handleLock.lock()
    defer { handleLock.unlock() }
    return liveHandle
  }
  /// Returns the current generation once libmpv has loaded the file and configured its VO
  /// with non-zero dimensions, so MPVRenderer only reports first-frame readiness for real video frames.
  func activeRenderableGeneration() -> UUID? {
    handleLock.lock()
    defer { handleLock.unlock() }
    return renderableGeneration
  }
  private func syncRenderableGeneration() {
    let next: UUID? = (active && snapshot.loaded && snapshot.voConfigured && snapshot.width > 0 && snapshot.height > 0)
      ? snapshot.generation : nil
    handleLock.lock()
    renderableGeneration = next
    handleLock.unlock()
  }
  /// Immediately wakes mpv's core thread to abort any stalled network open/read/seek without
  /// waiting behind queued synchronous work on `pili.mpv.client`.
  func abortPlayback() {
    handleLock.lock()
    if let h = liveHandle { pili_mpv_abort_playback(h) }
    handleLock.unlock()
  }
  private func initialize() {
    let created = mpv_create()
    guard let created else { startupError = "无法创建播放器"; return }
    let options = [
      "config": "no", "terminal": "no", "input-default-bindings": "no",
      "input-vo-keyboard": "no", "osc": "no", "idle": "yes", "keep-open": "yes",
      "vo": "libmpv", "ao": "audiounit", "hwdec": "videotoolbox",
      "keepaspect": "yes",
      // 10-bit HEVC/AV1 (HDR, 杜比视界, HDR Vivid) decodes to P010 by default. The iOS GLES
      // interop has no 16-bit normalized textures, so P010 planes were sampled as the wrong
      // type and showed red/green garbage. VideoToolbox converts to 8-bit NV12 in hardware;
      // mpv still tone-maps from the stream's PQ/HLG metadata.
      "hwdec-image-format": "nv12",
      "hwdec-codecs": "all", "audio-pitch-correction": "yes", "cache": "yes",
      "tls-verify": "yes", "network-timeout": "15", "video-sync": "audio",
      "hr-seek": "default", "demuxer-readahead-secs": "20",
      "stream-lavf-o": "reconnect=1,reconnect_streamed=1,reconnect_on_network_error=1,reconnect_delay_max=2",
      "sub-auto": "no", "audio-file-auto": "no", "ytdl": "no",
      "screenshot-format": "png", "screenshot-png-compression": "1",
    ]
    for (key, value) in options { mpv_set_option_string(created, key, value) }
    let result = mpv_initialize(created)
    if result < 0 {
      mpv_destroy(created)
      startupError = Self.message(result)
      return
    }
    handle = created
    handleLock.lock()
    liveHandle = created
    handleLock.unlock()
    for property in ["time-pos", "duration", "speed", "demuxer-cache-time"] {
      mpv_observe_property(created, 0, property, MPV_FORMAT_DOUBLE)
    }
    for property in ["pause", "paused-for-cache", "eof-reached", "vo-configured"] {
      mpv_observe_property(created, 0, property, MPV_FORMAT_FLAG)
    }
    mpv_observe_property(created, 0, "video-out-params", MPV_FORMAT_NODE)
    mpv_request_log_messages(created, "error")
    mpv_set_wakeup_callback(created, { raw in
      guard let raw else { return }
      Unmanaged<MPVCore>.fromOpaque(raw).takeUnretainedValue().wakeupSource?.add(data: 1)
    }, Unmanaged.passUnretained(self).toOpaque())
  }
  static func message(_ code: Int32) -> String { String(cString: mpv_error_string(code)) }
  func observe(_ receiver: @escaping (MPVSnapshot) -> Void) {
    mailboxLock.lock()
    self.receiver = receiver
    mailboxLock.unlock()
  }
  func observeRenderRecovery(_ receiver: @escaping (UUID, RenderRecovery) -> Void) {
    mailboxLock.lock()
    self.renderRecoveryReceiver = receiver
    mailboxLock.unlock()
  }
  func set(_ name: String, _ value: String) {
    queue.async { [weak self] in
      guard let self, !self.stopped, let handle = self.handle else { return }
      pili_mpv_set_property_async(handle, name, value)
    }
  }
  func renderFailed(_ code: Int32) {
    queue.async { [weak self] in
      guard let self, !self.stopped else { return }
      self.snapshot.failure = "视频渲染初始化失败：" + Self.message(code)
      self.publish()
    }
  }
  func rebindVideo(
    hardware: String, enabled: Bool, position: Double, rate: Double, host: Double,
    extraOptions: [String: String] = [:],
    after ready: DispatchGroup? = nil
  ) {
    queue.async { [weak self] in
      ready?.wait()
      guard let self, !self.stopped, self.active, let handle = self.handle else { return }
      for (key, value) in extraOptions { mpv_set_property_string(handle, key, value) }
      // Freeing an active render context clears the selected track but leaves the
      // vid option at auto. Writing auto again alone is a no-op in mpv 0.41.
      let target = position + max(0, ProcessInfo.processInfo.systemUptime - host) * rate
      let result = pili_mpv_rebind_video(handle, hardware, enabled ? 1 : 0, self.snapshot.loaded ? max(0, target) : -1)
      // Do not fail a paused playback session on foreground rebind (e.g. idle CDN socket closed
      // while screen was locked): keep controls/gestures intact so tapping play reconnects cleanly.
      if result < 0, self.snapshot.loaded, rate > 0 {
        self.snapshot.failure = Self.message(result)
        self.publish()
      }
    }
  }
  func load(_ url: String, audio: String?, reference: String, start: Double, paused: Bool,
            generation: UUID, options: [String: String], after ready: DispatchGroup? = nil) {
    queue.async { [weak self] in
      // The render context first (MPVRenderer.prepareForLoad): commands stay in order, and the
      // video output finds a context when the file opens.
      ready?.wait()
      guard let self, !self.stopped else { return }
      if let error = self.startupError {
        self.snapshot = MPVSnapshot(generation: generation)
        self.syncRenderableGeneration()
        self.snapshot.failure = error
        self.publish()
        return
      }
      guard let handle = self.handle else { return }
      self.active = true
      self.runAsync(["stop"])
      while mpv_wait_event(handle, 0).pointee.event_id != MPV_EVENT_NONE {}
      self.finishSeeks(false)
      self.snapshot = MPVSnapshot(generation: generation)
      self.snapshot.speed = Double(options["speed"] ?? "1") ?? 1
      self.syncRenderableGeneration()
      self.entryID = -1
      self.needsExternalAudio = !(audio ?? "").isEmpty
      for (key, value) in options { mpv_set_property_string(handle, key, value) }
      // Freeing an earlier mpv_render_context (e.g. when returning to a covered video page) clears
      // the selected video track internally in mpv 0.41 while leaving `vid=auto` unchanged, making
      // a plain `vid=auto` a no-op. Cycling `vid` through `no` -> `auto` forces re-selection.
      if options["vid"] != "no" {
        mpv_set_property_string(handle, "vid", "no")
        mpv_set_property_string(handle, "vid", "auto")
      }
      let code = pili_mpv_load(handle, url, audio ?? "", reference,
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36",
        start, paused ? 1 : 0)
      if code < 0 { self.snapshot.failure = Self.message(code) }
      self.snapshot.paused = paused
      self.publish()
      self.wakeupSource?.add(data: 1)
    }
  }
  func stop() {
    queue.async { [weak self] in
      guard let self, !self.stopped else { return }
      self.active = false
      self.runAsync(["stop"])
      self.finishSeeks(false)
      self.snapshot = MPVSnapshot()
      self.syncRenderableGeneration()
    }
  }
  func seek(_ seconds: Double, completion: @escaping (Bool) -> Void) {
    let request = UUID()
    queue.async { [weak self] in
      guard let self, !self.stopped, self.active else {
        DispatchQueue.main.async { completion(false) }
        return
      }
      self.finishSeeks(false)
      self.seekID = request
      self.seekSeq &+= 1
      let seq = self.seekSeq
      self.seekTarget = seconds
      self.seeks.append(completion)
      let code = self.runAsync(["seek", String(seconds), "absolute"], userdata: seq)
      if code < 0 {
        self.finishSeeks(false)
      } else {
        self.snapshot.ended = false
        self.snapshot.position = seconds
        self.snapshot.positionHost = ProcessInfo.processInfo.systemUptime
        self.publish()
      }
      self.queue.asyncAfter(deadline: .now() + .seconds(6)) { [weak self] in
        guard let self, self.seekID == request else { return }
        self.finishSeeks(false)
      }
    }
  }
  func command(_ arguments: [String]) async throws {
    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
      queue.async { [weak self] in
        guard let self, !self.stopped else { continuation.resume(throwing: CancellationError()); return }
        let result = self.run(arguments)
        if result < 0 { continuation.resume(throwing: NSError(domain: "libmpv", code: Int(result),
          userInfo: [NSLocalizedDescriptionKey: Self.message(result)])) }
        else { continuation.resume() }
      }
    }
  }
  @discardableResult private func run(_ arguments: [String]) -> Int32 {
    guard let handle else { return -1 }
    let allocated = arguments.map { strdup($0) }
    defer { allocated.forEach { free($0) } }
    let pointers: [UnsafePointer<CChar>?] = allocated.map { pointer in
      pointer.map { UnsafePointer<CChar>($0) }
    } + [nil]
    return pointers.withUnsafeBufferPointer { pili_mpv_command(handle, $0.baseAddress) }
  }
  @discardableResult private func runAsync(_ arguments: [String], userdata: UInt64 = 0) -> Int32 {
    guard let handle else { return -1 }
    let allocated = arguments.map { strdup($0) }
    defer { allocated.forEach { free($0) } }
    let pointers: [UnsafePointer<CChar>?] = allocated.map { pointer in
      pointer.map { UnsafePointer<CChar>($0) }
    } + [nil]
    return pointers.withUnsafeBufferPointer { pili_mpv_command_async(handle, userdata, $0.baseAddress) }
  }
  private func finishSeeks(_ success: Bool) {
    let pending = seeks
    seeks.removeAll()
    seekTarget = nil
    if !pending.isEmpty { DispatchQueue.main.async { pending.forEach { $0(success) } } }
  }
  private func scheduleDeferredPublish() {
    guard !stopped, active, !deferredPublishScheduled else { return }
    deferredPublishScheduled = true
    queue.asyncAfter(deadline: .now() + .milliseconds(100)) { [weak self] in
      guard let self else { return }
      self.deferredPublishScheduled = false
      guard !self.stopped, self.active else { return }
      if ProcessInfo.processInfo.systemUptime - self.lastPublish >= 0.095 {
        self.publish()
      }
    }
  }
  private func seedLoadedProperties(_ handle: OpaquePointer) {
    // mpv coalesces observations: equal values across two files need not emit again.
    // Seed the new generation even when duration, dimensions or speed are unchanged.
    func number(_ name: String, fallback: Double) -> Double {
      var value = fallback
      return mpv_get_property(handle, name, MPV_FORMAT_DOUBLE, &value) >= 0 && value.isFinite ? value : fallback
    }
    func flag(_ name: String, fallback: Bool) -> Bool {
      var value: Int32 = fallback ? 1 : 0
      return mpv_get_property(handle, name, MPV_FORMAT_FLAG, &value) >= 0 ? value != 0 : fallback
    }
    snapshot.position = max(0, number("time-pos", fallback: snapshot.position))
    snapshot.positionHost = ProcessInfo.processInfo.systemUptime
    snapshot.duration = max(0, number("duration", fallback: snapshot.duration))
    snapshot.speed = number("speed", fallback: snapshot.speed)
    snapshot.cacheEnd = number("demuxer-cache-time", fallback: snapshot.cacheEnd)
    snapshot.paused = flag("pause", fallback: snapshot.paused)
    snapshot.buffering = flag("paused-for-cache", fallback: snapshot.buffering)
    snapshot.voConfigured = flag("vo-configured", fallback: snapshot.voConfigured)
    var params = mpv_node()
    if mpv_get_property(handle, "video-out-params", MPV_FORMAT_NODE, &params) >= 0 {
      updateVideoSize(params)
      mpv_free_node_contents(&params)
    }
  }
  // dw/dh include pixel aspect and crop. GL applies any remaining rotation when it draws.
  private func updateVideoSize(_ params: mpv_node) {
    guard params.format == MPV_FORMAT_NODE_MAP, let list = params.u.list?.pointee,
      let keys = list.keys, let values = list.values else { return }
    var width: Int64 = 0, height: Int64 = 0, rotation: Int64 = 0
    for i in 0..<Int(list.num) where values[i].format == MPV_FORMAT_INT64 {
      guard let key = keys[i] else { continue }
      switch String(cString: key) {
      case "dw": width = values[i].u.int64
      case "dh": height = values[i].u.int64
      case "rotate": rotation = values[i].u.int64
      default: break
      }
    }
    guard width > 0, height > 0 else { return }
    let sideways = abs(rotation % 180) == 90
    snapshot.width = sideways ? height : width
    snapshot.height = sideways ? width : height
  }
  private func poll() {
    guard !stopped, let handle else { return }
    guard active else {
      // Drain stale idle events so wakeup callback stops firing when stopped.
      for _ in 0..<64 {
        if mpv_wait_event(handle, 0).pointee.event_id == MPV_EVENT_NONE { break }
      }
      return
    }
    var urgent = false
    var changed = false
    var drained = 0
    // A bounded drain also lets queued speed/seek/pause commands run during event bursts.
    for _ in 0..<256 {
      let event = mpv_wait_event(handle, 0).pointee
      if event.event_id == MPV_EVENT_NONE { break }
      drained += 1
      switch event.event_id {
      case MPV_EVENT_START_FILE:
        entryID = event.data.assumingMemoryBound(to: mpv_event_start_file.self).pointee.playlist_entry_id
      case MPV_EVENT_FILE_LOADED:
        seedLoadedProperties(handle)
        snapshot.loaded = true
        syncRenderableGeneration()
        if needsExternalAudio {
          var audioID: Int64 = 0
          if mpv_get_property(handle, "aid", MPV_FORMAT_INT64, &audioID) < 0 || audioID <= 0 {
            snapshot.failure = "独立音轨加载失败"
          }
        }
        urgent = true
      case MPV_EVENT_PLAYBACK_RESTART:
        if seekTarget != nil {
          var actual = 0.0
          if mpv_get_property(handle, "time-pos", MPV_FORMAT_DOUBLE, &actual) >= 0, actual.isFinite {
            snapshot.position = max(0, actual)
            snapshot.positionHost = ProcessInfo.processInfo.systemUptime
          }
          finishSeeks(true)
        }
        urgent = true
      case MPV_EVENT_COMMAND_REPLY:
        if event.reply_userdata == seekSeq, seekSeq != 0, event.error < 0, seekTarget != nil {
          finishSeeks(false)
        }
      case MPV_EVENT_END_FILE:
        let end = event.data.assumingMemoryBound(to: mpv_event_end_file.self).pointee
        if end.playlist_entry_id == entryID {
          if end.reason == MPV_END_FILE_REASON_ERROR {
            snapshot.failure = Self.message(end.error)
            finishSeeks(false)
          }
          if end.reason == MPV_END_FILE_REASON_EOF {
            snapshot.ended = true
            finishSeeks(true)
          }
          urgent = true
        }
      case MPV_EVENT_PROPERTY_CHANGE:
        let value = event.data.assumingMemoryBound(to: mpv_event_property.self).pointee
        guard let data = value.data else { continue }
        let name = String(cString: value.name)
        if value.format == MPV_FORMAT_DOUBLE {
          let number = data.assumingMemoryBound(to: Double.self).pointee
          guard number.isFinite else { continue }
          switch name {
          case "time-pos": snapshot.position = max(0, number); snapshot.positionHost = ProcessInfo.processInfo.systemUptime; changed = true
          case "duration": snapshot.duration = max(0, number); changed = true
          case "speed": snapshot.speed = number; urgent = true
          case "demuxer-cache-time": snapshot.cacheEnd = number; changed = true
          default: break
          }
        } else if value.format == MPV_FORMAT_FLAG {
          let flag = data.assumingMemoryBound(to: Int32.self).pointee != 0
          switch name {
          case "pause": snapshot.paused = flag; urgent = true
          case "paused-for-cache": snapshot.buffering = flag; urgent = true
          case "eof-reached": snapshot.ended = flag; urgent = true
          case "vo-configured":
            snapshot.voConfigured = flag
            syncRenderableGeneration()
            urgent = true
          default: break
          }
        } else if name == "video-out-params", value.format == MPV_FORMAT_NODE {
          updateVideoSize(data.assumingMemoryBound(to: mpv_node.self).pointee)
          syncRenderableGeneration()
          urgent = true
        }
      case MPV_EVENT_LOG_MESSAGE:
        guard let rawData = event.data else { continue }
        let msg = rawData.assumingMemoryBound(to: mpv_event_log_message.self).pointee
        let prefix = msg.prefix.map { String(cString: $0) } ?? ""
        let text = msg.text.map { String(cString: $0) } ?? ""
        handleLogMessage(prefix: prefix, text: text)
      default: break
      }
    }
    if urgent || (changed && ProcessInfo.processInfo.systemUptime - lastPublish >= 0.1) {
      publish()
    } else if changed {
      scheduleDeferredPublish()
    }
    if drained >= 256 {
      wakeupSource?.add(data: 1)
    }
  }
  private func handleLogMessage(prefix: String, text: String) {
    let lowerPrefix = prefix.lowercased()
    let lowerText = text.lowercased()
    let isRenderPrefix = lowerPrefix.contains("libmpv")
      || lowerPrefix.contains("vo/gpu")
      || lowerPrefix.contains("opengl")
      || lowerPrefix.contains("hwdec")
    let recovery: RenderRecovery?
    if lowerText.contains("error compiling shader")
      || lowerText.contains("error linking shader")
      || lowerText.contains("shader compilation failed")
      || lowerText.contains("shader linking failed")
      || lowerText.contains("failed compiling")
    {
      recovery = .shader
    } else if lowerText.contains("cvopenglestexturecache")
      || lowerText.contains("error creating iosurface texture")
      || lowerText.contains("unsupported cvpixelbuffer")
      || lowerText.contains("error mapping frame")
      || lowerText.contains("failed to map frame")
      || lowerText.contains("no suitable hwdec")
      || lowerText.contains("videotoolbox")
      || lowerText.contains("-12903")
      || lowerText.contains("invalid session")
      || lowerText.contains("vtdecompressionsession")
      || lowerText.contains("hardware decoding failed")
      || lowerText.contains("failed to decode frame")
      || lowerText.contains("error while decoding")
      || (isRenderPrefix && (lowerText.contains("unsupported format")
        || lowerText.contains("unsupported pixel format")))
    {
      recovery = .hardwareDecode
    } else {
      recovery = nil
    }
    guard let recovery else { return }
    let generation = snapshot.generation
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      self.mailboxLock.lock()
      let callback = self.renderRecoveryReceiver
      self.mailboxLock.unlock()
      callback?(generation, recovery)
    }
  }
  private func publish() {
    lastPublish = ProcessInfo.processInfo.systemUptime
    mailboxLock.lock()
    mailbox = snapshot
    let schedule = !deliveryQueued
    deliveryQueued = true
    mailboxLock.unlock()
    guard schedule else { return }
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      self.mailboxLock.lock()
      let value = self.mailbox
      let callback = self.receiver
      self.mailbox = nil
      self.deliveryQueued = false
      self.mailboxLock.unlock()
      if let value { callback?(value) }
    }
  }
  /// Called after the GL renderer has freed its render context.
  func shutdown() {
    abortPlayback()
    queue.async { [self] in
      guard !stopped else { return }
      stopped = true
      active = false
      finishSeeks(false)
      handleLock.lock()
      let h = handle
      liveHandle = nil
      renderableGeneration = nil
      handle = nil
      handleLock.unlock()
      wakeupSource?.cancel()
      wakeupSource = nil
      if let h {
        mpv_set_wakeup_callback(h, nil, nil)
        mpv_terminate_destroy(h)
      }
    }
  }
}
