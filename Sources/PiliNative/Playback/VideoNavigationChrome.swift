import QuartzCore
import SwiftUI
import UIKit

/// Drives a smooth, perceptual volume fade-out during a video page's dismiss animation so audio
/// reaches complete silence halfway through the card shrink transition instead of trailing past
/// the end of the animation. If an interactive swipe-back is cancelled, volume smoothly restores.
@MainActor final class PlaybackExitAudioFader: NSObject {
  private weak var engine: (any PlaybackEngine)?
  private var baseVolume: Float = 1
  private var wasMuted = false
  private var captured = false
  private var fadingOut = false
  private var displayLink: CADisplayLink?
  private var fadeStart: CFTimeInterval = 0
  private var fadeDuration: CFTimeInterval = 0.15
  private var fadeFrom: Float = 1
  private var fadeTo: Float = 0
  private var pauseOnFinish = false

  func begin(engine: (any PlaybackEngine)?) {
    guard let engine else { return }
    guard engine.timeControlStatus != .paused, !engine.isMuted, engine.presentationVolume > 0.001 else {
      return
    }
    if !captured || self.engine !== engine {
      stopDisplayLink()
      self.engine = engine
      baseVolume = engine.presentationVolume
      wasMuted = engine.isMuted
      captured = true
      fadingOut = false
    }
  }

  /// Tracks finger progress (0...1) during an interactive card-zoom swipe back.
  func setInteractiveProgress(_ progress: CGFloat) {
    guard captured, !fadingOut, let engine else { return }
    let clamped = max(0, min(1, Double(progress)))
    // Gentle perceptual ducking under the finger; drops smoothly as the card pulls away.
    let factor = Float(pow(max(0, 1 - clamped * 1.85), 1.6))
    engine.presentationVolume = baseVolume * factor
  }

  /// Commits a smooth perceptual fade-out to silence + pause over `duration` seconds
  /// (~0.14–0.16s, completing at the midpoint of the ~0.31–0.37s card shrink animation).
  func fadeOutAndPause(duration: TimeInterval) {
    guard captured, !fadingOut, let engine else { return }
    fadingOut = true
    let current = engine.presentationVolume
    if current <= 0.002 || duration <= 0.01 {
      finishSilence(on: engine)
      return
    }
    startRamp(from: current, to: 0, duration: duration, pauseOnFinish: true)
  }

  /// Smoothly restores the original volume if the user cancels an interactive swipe-back.
  func cancelAndRestore(duration: TimeInterval = 0.14) {
    guard captured, let engine else { reset(); return }
    fadingOut = false
    if !wasMuted && engine.isMuted { engine.isMuted = false }
    let current = engine.presentationVolume
    if abs(baseVolume - current) <= 0.01 {
      engine.presentationVolume = baseVolume
      reset()
      return
    }
    startRamp(from: current, to: baseVolume, duration: duration, pauseOnFinish: false)
  }

  /// Called once the page has fully stopped playback so a reused engine is never left muted at 0.
  func finishAfterStop() {
    stopDisplayLink()
    if captured, let engine {
      engine.presentationVolume = baseVolume
      engine.isMuted = wasMuted
    }
    captured = false
    fadingOut = false
    engine = nil
  }

  func reset() {
    stopDisplayLink()
    captured = false
    fadingOut = false
    engine = nil
  }

  private func finishSilence(on engine: any PlaybackEngine) {
    stopDisplayLink()
    engine.presentationVolume = 0
    engine.isMuted = true
    engine.pause()
  }

  private func startRamp(from: Float, to: Float, duration: TimeInterval, pauseOnFinish: Bool) {
    stopDisplayLink()
    fadeFrom = from
    fadeTo = to
    fadeDuration = max(0.02, duration)
    fadeStart = CACurrentMediaTime()
    self.pauseOnFinish = pauseOnFinish
    let link = CADisplayLink(target: self, selector: #selector(step))
    link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
    link.add(to: .main, forMode: .common)
    displayLink = link
  }

  @objc private func step() {
    guard let engine else { stopDisplayLink(); return }
    let elapsed = CACurrentMediaTime() - fadeStart
    let t = min(1.0, max(0.0, elapsed / fadeDuration))
    if pauseOnFinish {
      // Perceptual exponent (2.2) matches logarithmic hearing so audio feels smoothly receding
      // and completely disappears right around the midpoint of the card shrink animation.
      let value = fadeFrom * Float(pow(1.0 - t, 2.2))
      engine.presentationVolume = value
      if t >= 1.0 {
        finishSilence(on: engine)
      }
    } else {
      let eased = Float(1.0 - pow(1.0 - t, 2.0))
      engine.presentationVolume = fadeFrom + (fadeTo - fadeFrom) * eased
      if t >= 1.0 {
        engine.presentationVolume = fadeTo
        reset()
      }
    }
  }

  private func stopDisplayLink() {
    displayLink?.invalidate()
    displayLink = nil
  }
}

/// Keep the media and its UI alive while UIKit is deciding whether an interactive pop commits.
@MainActor private final class VideoPageDeparture {
  weak var navigation: UINavigationController?
  weak var page: UIViewController?
  let fader = PlaybackExitAudioFader()
  private var generation = 0
  /// Still the top page, with something presented over it (a picture viewer from the comments,
  /// a share sheet): the page has not been left, and the video keeps playing under the cover.
  private var covered: Bool {
    guard let page, let navigation, navigation.topViewController === page else { return false }
    return navigation.view.window?.rootViewController?.presentedViewController != nil
  }

  func appeared() {
    generation &+= 1
    fader.cancelAndRestore(duration: 0.12)
  }

  func leave(_ action: @escaping () -> Void) {
    generation &+= 1
    let ticket = generation
    let finish = {
      DispatchQueue.main.async {
        guard self.generation == ticket, !self.covered else { return }
        action()
        self.fader.finishAfterStop()
      }
    }
    if let transition = navigation?.transitionCoordinator {
      if transition.animate(alongsideTransition: nil, completion: { context in
        if context.isCancelled {
          self.fader.cancelAndRestore()
        } else {
          finish()
        }
      }) { return }
      if transition.isCancelled {
        fader.cancelAndRestore()
        return
      }
    }
    finish()
  }
}

/// Observes UIKit's `viewWillDisappear` so audio fade-out begins at frame 0 of the dismiss card
/// animation (SwiftUI's `.onDisappear` only fires after the pop animation has already ended).
private struct VideoExitAudioProbe: UIViewControllerRepresentable {
  let enabled: Bool
  let player: (any PlaybackEngine)?
  let fader: PlaybackExitAudioFader

  func makeUIViewController(context: Context) -> Probe { Probe() }
  func updateUIViewController(_ probe: Probe, context: Context) {
    probe.enabled = enabled
    probe.player = player
    probe.fader = fader
  }
  static func dismantleUIViewController(_ probe: Probe, coordinator: ()) {
    probe.cleanupListener()
  }

  final class Probe: UIViewController {
    var enabled = true
    weak var player: (any PlaybackEngine)?
    weak var fader: PlaybackExitAudioFader?
    private weak var ownerVC: UIViewController?

    override func loadView() {
      view = UIView()
      view.isUserInteractionEnabled = false
      view.accessibilityElementsHidden = true
    }

    override func didMove(toParent parent: UIViewController?) {
      super.didMove(toParent: parent)
      captureOwner()
    }

    override func viewDidAppear(_ animated: Bool) {
      super.viewDidAppear(animated)
      captureOwner()
      fader?.cancelAndRestore(duration: 0.12)
    }

    private func captureOwner() {
      guard let nav = navigationController else { return }
      if let top = nav.topViewController, let host = top.viewIfLoaded, view.isDescendant(of: host) {
        ownerVC = top
      }
    }

    func cleanupListener() {
      if let ownerVC { CardZoom.removePopListener(for: ownerVC) }
    }

    override func viewWillDisappear(_ animated: Bool) {
      super.viewWillDisappear(animated)
      guard enabled, let player, !InAppMiniPlayer.shared.owns(player), let fader, let nav = navigationController else { return }
      let owner = ownerVC ?? nav.transitionCoordinator?.viewController(forKey: .from)
      guard let owner else { return }
      // Only fade when this video page is actually being popped off the stack (not when pushing a
      // creator space on top or presenting a sheet/fullscreen over it).
      let popping = !nav.viewControllers.contains(owner)
      guard popping else { return }

      fader.begin(engine: player)

      guard let coordinator = nav.transitionCoordinator else {
        fader.fadeOutAndPause(duration: 0.14)
        return
      }

      if coordinator.isInteractive {
        CardZoom.registerPopListener(
          for: owner,
          onProgress: { [weak fader] progress in
            fader?.setInteractiveProgress(progress)
          },
          onEnd: { [weak fader] finished in
            if finished {
              fader?.fadeOutAndPause(duration: 0.14)
            } else {
              fader?.cancelAndRestore(duration: 0.15)
            }
          }
        )
        coordinator.notifyWhenInteractionChanges { [weak fader] context in
          if context.isCancelled {
            fader?.cancelAndRestore(duration: 0.15)
          } else {
            fader?.fadeOutAndPause(duration: 0.14)
          }
        }
        coordinator.animate(alongsideTransition: nil) { [weak self, weak fader, weak owner] context in
          if let owner { CardZoom.removePopListener(for: owner) }
          if context.isCancelled {
            fader?.cancelAndRestore(duration: 0.15)
          } else {
            fader?.fadeOutAndPause(duration: 0.06)
          }
          _ = self
        }
      } else {
        // Back button tap: ~0.37s card shrink -> fade smoothly to silence in 0.16s (midpoint).
        fader.fadeOutAndPause(duration: 0.16)
        coordinator.animate(alongsideTransition: nil) { [weak fader] context in
          if context.isCancelled { fader?.cancelAndRestore(duration: 0.15) }
        }
      }
    }
  }
}

private struct VideoPageNavigation: ViewModifier {
  let player: (any PlaybackEngine)?
  let stopOnDisappear: Bool
  let leave: () -> Void
  @State private var departure = VideoPageDeparture()
  func body(content: Content) -> some View {
    content.background {
      // Back from anywhere on the page but the player, whose sideways drags seek.
      LeadingEdgeNavigation(fullWidth: true) {
        departure.navigation = $0
        departure.page = $0.topViewController
      }.frame(width: 0, height: 0)
    }
    .background {
      VideoExitAudioProbe(enabled: stopOnDisappear, player: player, fader: departure.fader)
        .frame(width: 0, height: 0)
    }
      .onAppear { departure.appeared() }
      .onDisappear { if stopOnDisappear { departure.leave(leave) } }
  }
}

extension View {
  func videoPageNavigation(
    player: (any PlaybackEngine)? = nil,
    stopOnDisappear: Bool,
    leave: @escaping () -> Void
  ) -> some View {
    modifier(VideoPageNavigation(player: player, stopOnDisappear: stopOnDisappear, leave: leave))
  }
}
