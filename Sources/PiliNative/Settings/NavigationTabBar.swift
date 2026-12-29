import SwiftUI
import UIKit

/// Observe the root controller's navigation transitions without replacing either delegate.
struct NavigationTabBarProbe: UIViewControllerRepresentable {
  let changed: (Bool) -> Void
  func makeUIViewController(context: Context) -> Probe { Probe(changed: changed) }
  func updateUIViewController(_ controller: Probe, context: Context) {
    controller.changed = changed
  }
  static func dismantleUIViewController(_ controller: Probe, coordinator: ()) {
    controller.generation &+= 1
    controller.changed = { _ in }
  }

  final class Probe: UIViewController {
    var changed: (Bool) -> Void
    var generation = 0
    init(changed: @escaping (Bool) -> Void) {
      self.changed = changed
      super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func loadView() {
      view = UIView(); view.isUserInteractionEnabled = false; view.accessibilityElementsHidden = true
    }
    override func viewWillAppear(_ animated: Bool) { super.viewWillAppear(animated); observe() }
    override func viewWillDisappear(_ animated: Bool) { super.viewWillDisappear(animated); observe() }
    override func viewDidAppear(_ animated: Bool) {
      super.viewDidAppear(animated)
      settle()
    }

    private var isRevealing = false
    private var revealedTicket = -1

    private static func isInSelectedTab(_ nav: UINavigationController, of tabs: UITabBarController) -> Bool {
      guard let selected = tabs.selectedViewController else { return true }
      var current: UIViewController? = nav
      while let vc = current {
        if vc === selected { return true }
        current = vc.parent
      }
      return false
    }

    private static func resetBarTransforms(_ view: UIView) {
      if view.transform != .identity { view.transform = .identity }
      for sub in view.subviews { resetBarTransforms(sub) }
    }

    private static func stripBarAnimations(_ view: UIView) {
      view.layer.removeAllAnimations()
      if let sublayers = view.layer.sublayers {
        for layer in sublayers { layer.removeAllAnimations() }
      }
      for sub in view.subviews { stripBarAnimations(sub) }
    }

    private func revealTabBarCleanly(
      tabs: UITabBarController, nav: UINavigationController, root: UIViewController,
      ticket: Int, animateFade: Bool
    ) {
      let bar = tabs.tabBar
      let alreadyVisible: Bool
      if #available(iOS 18, *) {
        alreadyVisible = !tabs.isTabBarHidden && !bar.isHidden && bar.alpha > 0.95
      } else {
        alreadyVisible = !bar.isHidden && bar.alpha > 0.95
      }
      if alreadyVisible {
        isRevealing = false
        changed(false)
        return
      }
      isRevealing = true
      // Step 1: Unhide UIKit's tab bar and synchronize SwiftUI's toolbar visibility while
      // `bar.alpha == 0`. Keeping `tabBarMinimizeBehavior = .never` on arrival prevents iOS 26
      // from laying out a minimized left-edge orb over a scrolled-down ProfileView ("我的").
      UIView.performWithoutAnimation {
        bar.alpha = 0
        Self.resetBarTransforms(bar)
        if tabs.tabBarMinimizeBehavior != .never {
          tabs.tabBarMinimizeBehavior = .never
        }
        if #available(iOS 18, *), tabs.isTabBarHidden {
          tabs.setTabBarHidden(false, animated: false)
        }
        tabs.view.setNeedsLayout()
        tabs.view.layoutIfNeeded()
        bar.setNeedsLayout()
        bar.layoutIfNeeded()
        Self.stripBarAnimations(bar)
      }
      changed(false)

      // Step 2: Wait one RunLoop turn so SwiftUI's `.toolbar(.visible, for: .tabBar)` pass and
      // iOS 26's Liquid Glass selection lens settle onto the active tab while `bar.alpha == 0`,
      // then strip any implicit selection-orb jump and fade the settled Dock cleanly into view.
      DispatchQueue.main.async { [weak self, weak tabs, weak nav, weak root] in
        guard let self else { return }
        guard let tabs, let nav, let root, self.generation == ticket,
          nav.topViewController === root, Self.isInSelectedTab(nav, of: tabs)
        else {
          self.isRevealing = false
          return
        }
        let bar = tabs.tabBar
        UIView.performWithoutAnimation {
          Self.resetBarTransforms(bar)
          bar.setNeedsLayout()
          bar.layoutIfNeeded()
          Self.stripBarAnimations(bar)
        }
        if animateFade && !UIAccessibility.isReduceMotionEnabled {
          UIView.animate(
            withDuration: 0.18,
            delay: 0,
            options: [.curveEaseOut, .allowUserInteraction, .beginFromCurrentState]
          ) {
            bar.alpha = 1
          } completion: { [weak self] _ in
            if self?.generation == ticket { self?.isRevealing = false }
          }
        } else {
          bar.alpha = 1
          self.isRevealing = false
        }
      }
    }

    private func observe() {
      guard let nav = navigationController, let tabs = nav.tabBarController,
        let root = nav.viewControllers.first else { return }
      guard Self.isInSelectedTab(nav, of: tabs) else { return }
      generation &+= 1
      let ticket = generation
      isRevealing = false
      let bar = tabs.tabBar
      guard let transition = nav.transitionCoordinator else {
        let hidden = nav.topViewController !== root
        if hidden {
          bar.alpha = 0
          changed(true)
        } else {
          revealTabBarCleanly(tabs: tabs, nav: nav, root: root, ticket: ticket, animateFade: false)
        }
        return
      }
      // A modal presentation is not a push and must not change the underlying tab bar.
      let destination = transition.viewController(forKey: .to)
      let target = destination.flatMap { candidate in
        nav.viewControllers.contains(where: { $0 === candidate }) ? candidate : nil
      } ?? nav.topViewController
      let hide = target !== root

      if hide {
        // Push (or transition between two pushed pages): fade the bar out smoothly alongside the
        // transition and commit the hidden state only once the pushed page covers the screen,
        // avoiding any safe-area jump or opaque Liquid Glass snapshot artifact.
        transition.animate(alongsideTransition: { _ in bar.alpha = 0 }) { [weak self, weak nav] context in
          guard let self, let nav, let tabs = nav.tabBarController, self.generation == ticket else { return }
          let hidden = nav.topViewController !== nav.viewControllers.first
          if context.isCancelled && !hidden {
            self.revealTabBarCleanly(tabs: tabs, nav: nav, root: root, ticket: ticket, animateFade: false)
          } else {
            bar.alpha = hidden ? 0 : 1
            self.changed(hidden)
          }
        }
        return
      }

      // Pop back to root: reveal the real Liquid Glass Dock cleanly without stale ghost bitmaps.
      let triggerReveal: @MainActor (Bool) -> Void = { [weak self, weak nav, weak root] animateFade in
        guard let self, let nav, let root, let tabs = nav.tabBarController,
          self.revealedTicket != ticket, self.generation == ticket else { return }
        self.revealedTicket = ticket
        self.revealTabBarCleanly(tabs: tabs, nav: nav, root: root, ticket: ticket, animateFade: animateFade)
      }

      if transition.initiallyInteractive {
        // Keep safe areas stable while the finger is still dragging; the instant the user lifts
        // their finger to commit the pop, prepare and smoothly fade in the settled Dock while
        // the outgoing page finishes sliding off-screen.
        transition.notifyWhenInteractionChanges { context in
          guard !context.isCancelled else { return }
          triggerReveal(true)
        }
        transition.animate(alongsideTransition: nil) { [weak self, weak nav] context in
          guard let self, let nav, self.generation == ticket else { return }
          let hidden = nav.topViewController !== nav.viewControllers.first
          if hidden || context.isCancelled {
            bar.alpha = 0
            if #available(iOS 18, *), let tabs = nav.tabBarController, !tabs.isTabBarHidden {
              UIView.performWithoutAnimation { tabs.setTabBarHidden(true, animated: false) }
            }
            self.changed(true)
          } else {
            triggerReveal(true)
          }
        }
      } else {
        // Non-interactive pop (Back tap): prepare and fade the real Dock in during the pop itself
        // so the bottom area never turns into an empty gray bar waiting for completion.
        triggerReveal(true)
        transition.animate(alongsideTransition: nil) { [weak self, weak nav] context in
          guard let self, let nav, self.generation == ticket else { return }
          let hidden = nav.topViewController !== nav.viewControllers.first
          if hidden || context.isCancelled {
            bar.alpha = 0
            if #available(iOS 18, *), let tabs = nav.tabBarController, !tabs.isTabBarHidden {
              UIView.performWithoutAnimation { tabs.setTabBarHidden(true, animated: false) }
            }
            self.changed(true)
          }
        }
      }
    }

    private func settle() {
      guard let nav = navigationController, let tabs = nav.tabBarController,
        let root = nav.viewControllers.first else { return }
      guard Self.isInSelectedTab(nav, of: tabs) else { return }
      // Never bump `generation` while a navigation transition is still in flight; doing so
      // cancelled the active transition coordinator completion and delayed Dock restoration.
      guard nav.transitionCoordinator == nil else { return }
      let hidden = nav.topViewController !== root
      if hidden {
        generation &+= 1
        isRevealing = false
        tabs.tabBar.alpha = 0
        changed(true)
      } else if !isRevealing {
        generation &+= 1
        revealTabBarCleanly(tabs: tabs, nav: nav, root: root, ticket: generation, animateFade: false)
      }
    }
  }
}
