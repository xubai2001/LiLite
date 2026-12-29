import AVFoundation
import Combine
import SwiftUI
import UIKit

struct BulletScene {
  let id = UUID()
  let plan: BulletLayoutPlan, style: DanmakuStyle, point: CGFloat, scale: CGFloat
  /// Everything but the bullets themselves that shaped the plan (size, area, filters). Scenes that
  /// share it differ only by bullets added or recalled, so the surface keeps what is on screen.
  var rules = 0
  var area: Double = 0.5
}

/// Core Animation moves glyphs on a strictly monotonic local stage clock that is completely
/// decoupled from the video player's clock. Video stalls, buffering, seeks, and A/V sync wobble
/// never pull back or twitch already-visible bullets: during stalls or seeks no new bullets spawn,
/// while bullets already on screen finish gliding out smoothly at full frame rate.
struct BulletLayerSurface: UIViewRepresentable {
  let scene: BulletScene?
  let player: (any PlaybackEngine)?
  let inspector: BulletInspector?
  let fps: Int
  var backgroundPaused = false
  func makeUIView(context: Context) -> Surface { Surface() }
  func updateUIView(_ view: Surface, context: Context) {
    view.configure(scene, player, inspector, fps, backgroundPaused: backgroundPaused)
  }
  static func dismantleUIView(_ view: Surface, coordinator: ()) { view.close() }

  final class Surface: UIView {
    private struct BulletFingerprint: Hashable, Sendable {
      let entryID: Int64?
      let timeBits: UInt64
      let mode: Int
      let rgb: Int
      let text: String
      let sender: String?
      init(_ b: Bullet) {
        entryID = b.entryID
        timeBits = b.time.bitPattern
        mode = b.mode
        rgb = b.rgb
        text = b.text
        sender = b.sender
      }
    }

    private struct SpawnRequest: Sendable {
      let fingerprint: BulletFingerprint
      let bullet: Bullet
      let isSpecial: Bool
      let mode: Int
      let plannedLane: Int
      let width: CGFloat
      let duration: Double
      let mine: Bool
      let zOrder: CGFloat
      let videoDelta: Double
      let admittedStageTime: Double
      let rasterStyle: BulletRasterCache.Style
    }

    private struct Flight {
      let id: UUID
      let fingerprint: BulletFingerprint
      let bullet: Bullet
      let isSpecial: Bool
      let mode: Int
      let lane: Int
      let width: CGFloat
      let duration: Double
      let point: CGFloat
      let step: CGFloat
      let mine: Bool
      let layer: CALayer
      let raster: BulletRasterCache.Raster
      var launchStageTime: Double
      var endStageTime: Double
      var heldElapsed: Double?
    }

    private var scene: BulletScene?
    private weak var player: (any PlaybackEngine)?
    private weak var inspector: BulletInspector?
    private weak var boundItem: AnyObject?

    /// Plain CALayer driven exclusively by a monotonic local wall-clock timebase (never
    /// AVSynchronizedLayer and never re-anchored to player.currentTime()).
    private var stage: CALayer?
    private var stageSpeed: Float = 0
    private var stageOffset: CFTimeInterval = 1.0
    private var stageAnchor: CFTimeInterval = CACurrentMediaTime()
    private var lastActiveRate: Float = 1.0

    private var flights: [Flight] = []
    private var emitted: [BulletFingerprint: Double] = [:]
    private var failed = Set<BulletFingerprint>()
    private var pendingQueue: [SpawnRequest] = []
    private var pendingSet = Set<BulletFingerprint>()

    private var cursorVideoTime: Double?
    private var spawnFloorVideoTime: Double = 0
    private var needsResync = true
    private var sceneUpdatedForLiveOrPost = false

    private var tickTimer: Timer?
    private var itemWatch: AnyCancellable?
    private var stateWatch: AnyCancellable?
    private var seekWatch: AnyCancellable?
    private var picksWatch: AnyCancellable?
    private var jumpObserver: NSObjectProtocol?

    private var worker: Task<Void, Never>?
    private var ticket = UUID()
    private var lastSize = CGSize.zero
    private var fps = 0
    private var backgroundPaused = false

    override init(frame: CGRect) {
      super.init(frame: frame)
      isOpaque = false
      backgroundColor = .clear
      clipsToBounds = true
      isUserInteractionEnabled = false
    }
    required init?(coder: NSCoder) { nil }

    func configure(
      _ next: BulletScene?, _ source: (any PlaybackEngine)?, _ picker: BulletInspector?,
      _ frequency: Int, backgroundPaused pausedInBackground: Bool = false
    ) {
      if player !== source {
        close()
        player = source
        if let source {
          itemWatch = source.itemPublisher.dropFirst().sink { [weak self] _ in
            Task { @MainActor in self?.attachItem() }
          }
        }
      }
      let bgChanged = backgroundPaused != pausedInBackground
      backgroundPaused = pausedInBackground
      let changed = scene?.id != next?.id || fps != frequency
      if changed {
        if let old = scene, let next, fps == frequency, old.rules == next.rules, old.style == next.style,
          old.point == next.point, old.scale == next.scale
        {
          // Same geometry & style (next 6-minute segment, posted/recalled comment, or live chat batch):
          // keep every bullet currently in flight completely untouched.
          removeRecalledOwnFlights(in: next.plan)
          sceneUpdatedForLiveOrPost = true
        } else {
          clearFlights()
          needsResync = true
        }
        scene = next
        fps = frequency
      }
      if inspector !== picker {
        inspector = picker
        picksWatch = picker?.$pick.dropFirst().sink { [weak self] _ in
          Task { @MainActor in self?.syncHeldFlight() }
        }
      }
      bindInspector()
      attachItem()
      if bgChanged {
        if backgroundPaused {
          tickTimer?.invalidate()
          tickTimer = nil
          setStageSpeed(0)
        } else {
          ensureTickTimer()
          needsResync = true
          syncStageSpeed()
          tick()
        }
      } else if changed && !backgroundPaused {
        tick()
      }
    }

    private func ensureTickTimer() {
      guard boundItem != nil, !backgroundPaused, tickTimer == nil else { return }
      let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
        MainActor.assumeIsolated { self?.tick() }
      }
      tickTimer = timer
      RunLoop.main.add(timer, forMode: .common)
    }

    override func didMoveToWindow() {
      super.didMoveToWindow()
      attachItem()
    }

    override func layoutSubviews() {
      super.layoutSubviews()
      guard lastSize != bounds.size else { return }
      let previous = lastSize
      lastSize = bounds.size
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      stage?.frame = bounds
      if !flights.isEmpty, previous.width > 1, previous.height > 1, bounds.width > 1, bounds.height > 1 {
        // Re-anchor active flights to the updated bounds instead of wiping them away during
        // aspect-ratio settle or minor layout transitions.
        for flight in flights { applyAnimation(to: flight) }
      } else {
        clearFlights()
      }
      CATransaction.commit()
      needsResync = true
      if !backgroundPaused { tick() }
    }

    // MARK: - Monotonic Stage Clock

    private func stageNow() -> CFTimeInterval {
      guard stageSpeed > 0 else { return stageOffset }
      return stageOffset + (CACurrentMediaTime() - stageAnchor) * Double(stageSpeed)
    }

    private func setStageSpeed(_ newSpeed: Float) {
      let clamped: Float = (newSpeed.isFinite && newSpeed > 0) ? min(10, newSpeed) : 0
      guard let stage else {
        stageSpeed = clamped
        return
      }
      guard abs(clamped - stageSpeed) > 0.001 || stage.beginTime == 0 else { return }
      let current = stageNow()
      let wall = CACurrentMediaTime()
      stageOffset = current
      stageAnchor = wall
      stageSpeed = clamped
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      stage.speed = clamped
      stage.timeOffset = current
      stage.beginTime = wall
      CATransaction.commit()
    }

    private func syncStageSpeed() {
      guard !backgroundPaused, let player else {
        setStageSpeed(0)
        return
      }
      switch player.timeControlStatus {
      case .paused:
        // Explicit pause (or ended): cleanly freeze bullets in place with zero jump.
        setStageSpeed(0)
      case .playing:
        let rate = player.rate > 0 ? player.rate : player.defaultRate
        lastActiveRate = (rate.isFinite && rate > 0) ? min(10, max(0.25, rate)) : 1.0
        setStageSpeed(lastActiveRate)
      case .waitingToPlayAtSpecifiedRate:
        // Video is stalling, buffering, or seeking: keep existing bullets gliding smoothly
        // at their current velocity so they finish naturally without ever twitching.
        let fallback = player.defaultRate
        if lastActiveRate <= 0 {
          lastActiveRate = (fallback.isFinite && fallback > 0) ? min(10, max(0.25, fallback)) : 1.0
        }
        setStageSpeed(lastActiveRate)
      @unknown default:
        setStageSpeed(lastActiveRate)
      }
    }

    // MARK: - Lifecycle

    private func attachItem() {
      let item = window == nil || scene == nil ? nil : player?.playbackItem
      guard boundItem !== item else { return }
      detachItem()
      guard let item, let player else { return }
      boundItem = item
      let host = CALayer()
      host.frame = bounds
      let wall = CACurrentMediaTime()
      stageOffset = 1.0
      stageAnchor = wall
      stageSpeed = 0
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      host.speed = 0
      host.timeOffset = stageOffset
      host.beginTime = wall
      layer.addSublayer(host)
      CATransaction.commit()
      stage = host
      needsResync = true
      cursorVideoTime = nil
      emitted.removeAll()
      failed.removeAll()

      stateWatch = player.statePublisher.sink { [weak self] _ in
        Task { @MainActor in
          guard let self, !self.backgroundPaused else { return }
          self.tick()
        }
      }
      seekWatch = PictureSession.shared(player).seekChanged.sink { [weak self] _ in
        Task { @MainActor in
          guard let self else { return }
          if let player = self.player, PictureSession.shared(player).target(for: player.playbackItem) != nil {
            self.needsResync = true
          }
          if !self.backgroundPaused { self.tick() }
        }
      }
      jumpObserver = NotificationCenter.default.addObserver(
        forName: player.engineKind == .mpv ? .piliEngineTimeJumped : .AVPlayerItemTimeJumped,
        object: item, queue: .main
      ) { [weak self] _ in
        MainActor.assumeIsolated {
          // Only mark spawner for resync on time jump; never yank or destroy already-gliding bullets.
          self?.needsResync = true
          if self?.backgroundPaused == false { self?.tick() }
        }
      }
      ensureTickTimer()
      bindInspector()
      if !backgroundPaused { tick() }
    }

    private func clearFlights() {
      ticket = UUID()
      worker?.cancel()
      worker = nil
      pendingQueue.removeAll()
      pendingSet.removeAll()
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      for flight in flights { flight.layer.removeFromSuperlayer() }
      CATransaction.commit()
      flights.removeAll()
      emitted.removeAll()
      failed.removeAll()
      cursorVideoTime = nil
    }

    private func detachItem() {
      tickTimer?.invalidate()
      tickTimer = nil
      if let jumpObserver { NotificationCenter.default.removeObserver(jumpObserver) }
      jumpObserver = nil
      stateWatch = nil
      seekWatch = nil
      clearFlights()
      stage?.removeFromSuperlayer()
      stage = nil
      boundItem = nil
      stageSpeed = 0
    }

    func close() {
      detachItem()
      itemWatch = nil
      picksWatch = nil
      inspector = nil
      scene = nil
      player = nil
    }

    private func removeRecalledOwnFlights(in nextPlan: BulletLayoutPlan) {
      let ownFlights = flights.filter(\.mine)
      guard !ownFlights.isEmpty else { return }
      var removeIDs = Set<UUID>()
      for flight in ownFlights {
        let present: Bool
        if flight.isSpecial {
          present = Self.locate(flight.bullet, in: nextPlan.special, { $0 }) != nil
        } else {
          present = Self.locate(flight.bullet, in: nextPlan.rows, { $0.bullet }) != nil
        }
        if !present { removeIDs.insert(flight.id) }
      }
      guard !removeIDs.isEmpty else { return }
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      flights.removeAll { flight in
        guard removeIDs.contains(flight.id) else { return false }
        flight.layer.removeFromSuperlayer()
        return true
      }
      CATransaction.commit()
    }

    private static func locate<T>(_ target: Bullet, in entries: [T], _ bullet: (T) -> Bullet) -> Int? {
      var lo = 0, hi = entries.count
      while lo < hi {
        let m = lo + (hi - lo) / 2
        if bullet(entries[m]).time < target.time { lo = m + 1 } else { hi = m }
      }
      while lo < entries.count, bullet(entries[lo]).time == target.time {
        if bullet(entries[lo]) == target { return lo }
        lo += 1
      }
      return nil
    }

    // MARK: - Tick, Reap & Decoupled Spawning

    private func reapExpiredFlights(at now: Double) {
      guard !flights.isEmpty else { return }
      var expired = false
      for flight in flights where flight.heldElapsed == nil && now >= flight.endStageTime + 0.05 {
        expired = true
        break
      }
      guard expired else { return }
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      flights.removeAll { flight in
        guard flight.heldElapsed == nil && now >= flight.endStageTime + 0.05 else { return false }
        flight.layer.removeFromSuperlayer()
        return true
      }
      CATransaction.commit()
    }

    private func tick() {
      syncStageSpeed()
      let nowStage = stageNow()
      reapExpiredFlights(at: nowStage)

      guard let scene, let player, let item = boundItem, item === player.playbackItem,
        bounds.width > 0, bounds.height > 0
      else { return }

      let isSeeking = PictureSession.shared(player).target(for: item) != nil
      let isPlaying = player.timeControlStatus == .playing && player.playbackReady && player.rate > 0
      let videoNow = player.currentTime().seconds

      // Never spawn new bullets while paused, buffering, stalling, or seeking.
      // Existing flights continue moving on their independent monotonic stage clock.
      guard isPlaying, !isSeeking, videoNow.isFinite, videoNow >= 0 else {
        if isSeeking { needsResync = true }
        return
      }

      let liveUpdate = sceneUpdatedForLiveOrPost
      sceneUpdatedForLiveOrPost = false

      let scanLower: Double
      let scanUpper: Double = videoNow
      if needsResync || cursorVideoTime == nil {
        needsResync = false
        emitted.removeAll()
        failed.removeAll()
        spawnFloorVideoTime = max(0, videoNow - 0.35)
        scanLower = spawnFloorVideoTime
        cursorVideoTime = videoNow
      } else if let prev = cursorVideoTime {
        if videoNow < prev - 0.5 || videoNow > prev + 2.0 {
          // Unannounced seek / chapter skip: leave existing flights to finish cleanly,
          // and begin spawning new bullets from the new video timestamp.
          emitted.removeAll()
          failed.removeAll()
          spawnFloorVideoTime = max(0, videoNow - 0.25)
          scanLower = spawnFloorVideoTime
          cursorVideoTime = videoNow
        } else if videoNow <= prev + 0.001 {
          // Video clock did not advance (micro-stall or slight A/V sync backward wobble).
          // Do not spawn new VOD bullets; only admit freshly arrived live/own bullets if scene updated.
          guard liveUpdate else { return }
          scanLower = max(spawnFloorVideoTime, videoNow - 1.5)
        } else {
          // Healthy forward playback: also look slightly behind cursor (bounded by spawnFloorVideoTime)
          // so newly posted own bullets and live-stream messages are never missed while `emitted`
          // guarantees zero duplicates.
          scanLower = max(spawnFloorVideoTime, min(prev, videoNow - 1.2))
          cursorVideoTime = videoNow
        }
      } else {
        return
      }

      enqueueNewBullets(scene: scene, from: scanLower, through: scanUpper, videoNow: videoNow, stageTime: nowStage)
    }

    private func enqueueNewBullets(
      scene: BulletScene, from lower: Double, through upper: Double,
      videoNow: Double, stageTime: Double
    ) {
      let plan = scene.plan
      let activeRegular = flights.filter { !$0.isSpecial }.count + pendingQueue.filter { !$0.isSpecial }.count
      let activeSpecial = flights.filter(\.isSpecial).count + pendingQueue.filter(\.isSpecial).count
      let regularBudget = max(0, 96 - activeRegular)
      let specialBudget = max(0, 24 - activeSpecial)

      var added: [SpawnRequest] = []
      if regularBudget > 0 {
        let indices = plan.regularRange(from: lower, through: upper, limit: 128)
        var taken = 0
        for i in indices {
          if taken >= regularBudget { break }
          let p = plan.rows[i]
          let fp = BulletFingerprint(p.bullet)
          guard emitted[fp] == nil, !failed.contains(fp), !pendingSet.contains(fp) else { continue }
          emitted[fp] = p.bullet.time
          pendingSet.insert(fp)
          let style = BulletRasterCache.style(
            p.bullet, repeats: p.repeats, point: scene.point, layout: scene.style, scale: scene.scale)
          added.append(SpawnRequest(
            fingerprint: fp, bullet: p.bullet, isSpecial: false, mode: p.mode,
            plannedLane: p.lane, width: p.width, duration: p.duration, mine: p.mine,
            zOrder: CGFloat(i + 1), videoDelta: min(0.12, max(0, videoNow - p.bullet.time)),
            admittedStageTime: stageTime, rasterStyle: style))
          taken += 1
        }
      }

      if specialBudget > 0 {
        let indices = plan.effectsRange(from: lower, through: upper, limit: 32)
        var taken = 0
        for i in indices {
          if taken >= specialBudget { break }
          let b = plan.special[i]
          guard let sp = b.special, sp.duration > 0 else { continue }
          let fp = BulletFingerprint(b)
          guard emitted[fp] == nil, !failed.contains(fp), !pendingSet.contains(fp) else { continue }
          emitted[fp] = b.time
          pendingSet.insert(fp)
          let style = BulletRasterCache.style(
            b, repeats: 1, point: scene.point, layout: scene.style, scale: scene.scale)
          added.append(SpawnRequest(
            fingerprint: fp, bullet: b, isSpecial: true, mode: b.mode,
            plannedLane: 0, width: 0, duration: sp.duration, mine: false,
            zOrder: CGFloat(i) - CGFloat(plan.special.count),
            videoDelta: min(0.12, max(0, videoNow - b.time)),
            admittedStageTime: stageTime, rasterStyle: style))
          taken += 1
        }
      }

      // Bound emitted history on long videos without dropping active, pending, or lookback entries.
      if emitted.count > 2048 {
        let cutoff = videoNow - 5.0
        var active = pendingSet
        for flight in flights { active.insert(flight.fingerprint) }
        emitted = emitted.filter { $0.value >= cutoff || active.contains($0.key) }
      }

      guard !added.isEmpty else { return }
      pendingQueue.append(contentsOf: added)
      if pendingQueue.count > 96 {
        let dropCount = pendingQueue.count - 96
        for dropped in pendingQueue.prefix(dropCount) { pendingSet.remove(dropped.fingerprint) }
        pendingQueue.removeFirst(dropCount)
      }
      startWorkerIfNeeded()
    }

    private func startWorkerIfNeeded() {
      guard worker == nil, !pendingQueue.isEmpty else { return }
      let batch = pendingQueue
      pendingQueue.removeAll(keepingCapacity: true)
      let token = ticket
      worker = Task.detached(priority: .userInitiated) { [weak self] in
        var ready = [(SpawnRequest, BulletRasterCache.Raster?)]()
        ready.reserveCapacity(6)
        for (index, request) in batch.enumerated() {
          guard !Task.isCancelled else { return }
          let image = autoreleasepool { BulletRasterCache.shared.image(request.rasterStyle) }
          ready.append((request, image))
          if ready.count == 6 || index + 1 == batch.count {
            await self?.install(ready, token: token)
            ready.removeAll(keepingCapacity: true)
          }
        }
        await self?.workerFinished(token)
      }
    }

    private func workerFinished(_ token: UUID) {
      guard token == ticket else { return }
      worker = nil
      if !pendingQueue.isEmpty { startWorkerIfNeeded() }
    }

    // MARK: - Collision-Free Lane Resolution & Mounting

    private func laneAvailable(
      _ lane: Int, mode: Int, launch: Double, duration: Double, width: CGFloat
    ) -> Bool {
      let canvasWidth = max(1, Double(bounds.width))
      let w = Double(width)
      let isFixed = mode == 4 || mode == 5
      for flight in flights where !flight.isSpecial && flight.lane == lane && flight.heldElapsed == nil {
        if isFixed {
          if (flight.mode == 4 || flight.mode == 5) && flight.endStageTime > launch + 0.05 {
            return false
          }
        } else if flight.mode == mode {
          let prevWidth = Double(flight.width)
          let prevEntered = flight.launchStageTime + flight.duration * (prevWidth / (canvasWidth + prevWidth))
          if launch < prevEntered + 0.06 { return false }
          let newReachesFar = launch + duration * (canvasWidth / (canvasWidth + w))
          if flight.endStageTime > newReachesFar + 0.02 { return false }
        }
      }
      return true
    }

    private func resolveLane(
      preferred: Int, mode: Int, launch: Double, duration: Double,
      width: CGFloat, mine: Bool, scene: BulletScene
    ) -> Int? {
      let count = BulletLanes.count(
        height: Double(bounds.height), area: scene.area,
        step: Double(scene.point) * scene.style.lineHeight)
      guard count > 0 else { return nil }
      let clamped = min(count - 1, max(0, preferred))
      if laneAvailable(clamped, mode: mode, launch: launch, duration: duration, width: width) {
        return clamped
      }
      let order: [Int] = mode == 4 ? Array((0..<count).reversed()) : Array(0..<count)
      for candidate in order where candidate != clamped {
        if laneAvailable(candidate, mode: mode, launch: launch, duration: duration, width: width) {
          return candidate
        }
      }
      if mine || scene.style.dense { return clamped }
      return nil
    }

    private func install(_ batch: [(SpawnRequest, BulletRasterCache.Raster?)], token: UUID) {
      guard token == ticket, let scene, let stage else { return }
      let nowStage = stageNow()
      let step = scene.point * scene.style.lineHeight
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      defer { CATransaction.commit() }

      for (request, raster) in batch {
        pendingSet.remove(request.fingerprint)
        guard let raster else {
          failed.insert(request.fingerprint)
          continue
        }
        // Drop stale requests that sat behind a long pause/background gap before raster finished.
        if nowStage - request.admittedStageTime > 0.75 { continue }

        let launch = max(AVCoreAnimationBeginTimeAtZero, nowStage - request.videoDelta)
        let resolvedLane: Int
        if request.isSpecial {
          resolvedLane = 0
        } else {
          guard let lane = resolveLane(
            preferred: request.plannedLane, mode: request.mode, launch: launch,
            duration: request.duration, width: request.width, mine: request.mine, scene: scene)
          else { continue }
          resolvedLane = lane
        }

        let plane = CALayer()
        plane.anchorPoint = .zero
        plane.zPosition = request.zOrder
        if request.isSpecial, let sp = request.bullet.special {
          let glyph = CALayer()
          glyph.anchorPoint = .zero
          glyph.contents = raster.image
          glyph.contentsScale = raster.scale
          glyph.bounds = CGRect(origin: .zero, size: raster.size)
          glyph.position = CGPoint(x: -raster.inset, y: -raster.inset)
          plane.setAffineTransform(
            CGAffineTransform(rotationAngle: sp.angle * .pi / 180)
              .scaledBy(x: cos(sp.tilt * .pi / 180), y: 1))
          plane.addSublayer(glyph)
        } else if request.mine {
          let glyph = CALayer()
          glyph.anchorPoint = .zero
          glyph.contents = raster.image
          glyph.contentsScale = raster.scale
          glyph.bounds = CGRect(origin: .zero, size: raster.size)
          glyph.position.x = 2
          plane.bounds.size = CGSize(width: request.width, height: scene.point * 1.3)
          plane.borderColor = UIColor.green.cgColor
          plane.borderWidth = max(0.5, scene.style.stroke)
          plane.addSublayer(glyph)
        } else {
          // Single CALayer for regular bullets halves CoreAnimation layer count & compositing work.
          plane.contents = raster.image
          plane.contentsScale = raster.scale
          plane.bounds = CGRect(origin: .zero, size: raster.size)
        }
        stage.addSublayer(plane)

        let flight = Flight(
          id: UUID(), fingerprint: request.fingerprint, bullet: request.bullet,
          isSpecial: request.isSpecial, mode: request.mode, lane: resolvedLane,
          width: request.width, duration: request.duration, point: scene.point,
          step: step, mine: request.mine, layer: plane, raster: raster,
          launchStageTime: launch, endStageTime: launch + request.duration, heldElapsed: nil)
        applyAnimation(to: flight)
        flights.append(flight)
      }
    }

    private func frame(for flight: Flight, elapsed: Double) -> (CGPoint, Float) {
      let size = bounds.size
      if flight.isSpecial, let sp = flight.bullet.special {
        let f = sp.frame(elapsed)
        return (CGPoint(x: f.x * size.width, y: f.y * size.height), Float(f.opacity))
      }
      let origin = BulletTrackFrame.rect(
        mode: flight.mode, lane: flight.lane, width: flight.width, point: flight.point,
        step: flight.step, elapsed: elapsed, duration: flight.duration, size: size)?.origin ?? .zero
      return (origin, 1)
    }

    private func applyAnimation(to flight: Flight) {
      let layer = flight.layer
      layer.removeAllAnimations()
      if let held = flight.heldElapsed {
        let pose = frame(for: flight, elapsed: min(flight.duration, max(0, held)))
        layer.position = pose.0
        layer.opacity = pose.1
        return
      }
      let duration = flight.duration
      let first = frame(for: flight, elapsed: 0)
      let last = frame(for: flight, elapsed: duration)
      layer.position = first.0
      layer.opacity = 0

      let alpha = CABasicAnimation(keyPath: "opacity")
      alpha.fromValue = first.1
      alpha.toValue = last.1
      alpha.duration = duration
      var animations: [CAAnimation] = [alpha]

      let moves = first.0 != last.0
      if moves {
        if flight.isSpecial, let sp = flight.bullet.special {
          var times = [0.0]
          if sp.delay > 0 && sp.delay < duration { times.append(sp.delay) }
          let end = min(duration, sp.delay + sp.movement)
          if end > sp.delay {
            for n in 1...20 { times.append(sp.delay + (end - sp.delay) * Double(n) / 20) }
          } else if sp.delay < duration {
            times.append(min(duration, sp.delay + 0.00001))
          }
          if times.last! < duration { times.append(duration) }
          let motion = CAKeyframeAnimation(keyPath: "position")
          motion.keyTimes = times.map { NSNumber(value: $0 / duration) }
          motion.values = times.map { NSValue(cgPoint: frame(for: flight, elapsed: $0).0) }
          motion.duration = duration
          animations.append(motion)
        } else {
          let motion = CABasicAnimation(keyPath: "position")
          motion.fromValue = NSValue(cgPoint: first.0)
          motion.toValue = NSValue(cgPoint: last.0)
          motion.duration = duration
          animations.append(motion)
        }
      }

      let group = CAAnimationGroup()
      group.animations = animations
      group.duration = duration
      group.beginTime = max(AVCoreAnimationBeginTimeAtZero, flight.launchStageTime)
      group.isRemovedOnCompletion = false
      group.timingFunction = CAMediaTimingFunction(name: .linear)
      if let screen = window?.windowScene?.screen {
        let maxHz = Float(screen.maximumFramesPerSecond)
        if fps > 0 {
          let hz = Float(min(fps, screen.maximumFramesPerSecond))
          group.preferredFrameRateRange = .init(minimum: min(30, hz), maximum: hz, preferred: hz)
        } else if moves && maxHz > 60 {
          // Unlock full ProMotion 80–120Hz cadence for scrolling bullets instead of throttling to video fps.
          group.preferredFrameRateRange = .init(minimum: min(60, maxHz), maximum: maxHz, preferred: maxHz)
        }
      }
      layer.add(group, forKey: "bullet")
    }

    // MARK: - Live Inspector Hit-Testing & Tap-to-Pause

    private func bindInspector() {
      guard let inspector else { return }
      if scene == nil {
        inspector.locate = nil
        inspector.snapshot = nil
        return
      }
      inspector.playhead = { [weak self] in self?.stageNow() ?? 0 }
      inspector.snapshot = { [weak self] in self?.visibleBullets() ?? [] }
      inspector.locate = { [weak self] point in self?.hitTestBullet(at: point) }
    }

    private func currentRect(for flight: Flight, at now: Double) -> CGRect? {
      let elapsed = flight.heldElapsed ?? (now - flight.launchStageTime)
      guard elapsed >= 0, elapsed <= flight.duration else { return nil }
      if flight.isSpecial, let sp = flight.bullet.special {
        let f = sp.frame(elapsed)
        let tilt = cos(sp.tilt * .pi / 180)
        guard f.opacity > 0.01, abs(tilt) > 0.001 else { return nil }
        let transform = CGAffineTransform(translationX: f.x * bounds.width, y: f.y * bounds.height)
          .rotated(by: sp.angle * .pi / 180)
          .scaledBy(x: tilt, y: 1)
        let base = CGRect(origin: .zero, size: flight.raster.size)
        return base.applying(transform)
      }
      return BulletTrackFrame.rect(
        mode: flight.mode, lane: flight.lane, width: flight.width, point: flight.point,
        step: flight.step, elapsed: elapsed, duration: flight.duration, size: bounds.size)
    }

    private func visibleBullets() -> [Bullet] {
      let now = stageNow()
      let extent = CGRect(origin: .zero, size: bounds.size)
      var fixed: [Bullet] = [], scrolling: [Bullet] = [], advanced: [Bullet] = []
      for flight in flights {
        guard let rect = currentRect(for: flight, at: now), extent.intersects(rect) else { continue }
        if flight.isSpecial { advanced.append(flight.bullet) }
        else if flight.mode == 4 || flight.mode == 5 { fixed.append(flight.bullet) }
        else { scrolling.append(flight.bullet) }
      }
      return fixed + scrolling + advanced
    }

    private func hitTestBullet(at point: CGPoint) -> BulletPick? {
      let now = stageNow()
      let extent = CGRect(origin: .zero, size: bounds.size)
      for (index, flight) in flights.enumerated().reversed() {
        guard let rect = currentRect(for: flight, at: now), extent.intersects(rect),
          rect.insetBy(dx: -2, dy: -2).contains(point)
        else { continue }
        let elapsed = flight.heldElapsed ?? (now - flight.launchStageTime)
        return BulletPick(
          index: index, sample: flight.bullet.time + elapsed, duration: flight.duration,
          bullet: flight.bullet, rect: rect, text: flight.bullet.special?.text ?? flight.bullet.text)
      }
      return nil
    }

    private func syncHeldFlight() {
      let now = stageNow()
      let pickedBullet = inspector?.pick?.bullet
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      defer { CATransaction.commit() }
      for idx in flights.indices {
        let shouldHold = pickedBullet.map { $0 == flights[idx].bullet } ?? false
        if shouldHold && flights[idx].heldElapsed == nil {
          let elapsed = min(flights[idx].duration, max(0, now - flights[idx].launchStageTime))
          flights[idx].heldElapsed = elapsed
          applyAnimation(to: flights[idx])
        } else if !shouldHold, let held = flights[idx].heldElapsed {
          flights[idx].heldElapsed = nil
          flights[idx].launchStageTime = max(AVCoreAnimationBeginTimeAtZero, now - held)
          flights[idx].endStageTime = flights[idx].launchStageTime + flights[idx].duration
          applyAnimation(to: flights[idx])
        }
      }
    }
  }
}
