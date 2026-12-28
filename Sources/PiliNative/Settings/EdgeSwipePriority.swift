import SwiftUI
import UIKit
import WebKit

/// A pushed page can reserve its leading edge for Back while keeping its horizontal pager
/// or player controls interactive elsewhere. At the root, the pager owns the entire width.
struct LeadingEdgeNavigation: UIViewControllerRepresentable {
  var fullWidth = false
  var didAttach: (UINavigationController) -> Void = { _ in }
  func makeUIViewController(context: Context) -> Probe { Probe() }
  func updateUIViewController(_ probe: Probe, context: Context) {
    probe.fullWidth = fullWidth
    probe.didAttach = didAttach
  }
  static func dismantleUIViewController(_ probe: Probe, coordinator: ()) { probe.detach() }

  final class Probe: UIViewController, UIGestureRecognizerDelegate {
    var fullWidth = false
    var didAttach: (UINavigationController) -> Void = { _ in }
    private weak var nav: UINavigationController?
    private weak var owner: UIViewController?
    private var pan: UIPanGestureRecognizer?
    private var contentWasEnabled: Bool?
    private var driver: LeadingPopTransition?
    private var visible = false

    override func loadView() {
      view = UIView()
      view.isUserInteractionEnabled = false
    }
    private var edgeWasEnabled: Bool?
    override func viewDidAppear(_ animated: Bool) {
      super.viewDidAppear(animated)
      visible = true
      uncover()
      attach()
    }
    override func viewWillDisappear(_ animated: Bool) {
      super.viewWillDisappear(animated)
      visible = false
      // Covered by something presented over the page (a picture viewer), not left: Back stays
      // off, the system's edge swipe too, so a swipe inside the cover never pops the page beneath.
      if let nav, let owner, nav.topViewController === owner,
        nav.view.window?.rootViewController?.presentedViewController != nil {
        if edgeWasEnabled == nil, let edge = nav.interactivePopGestureRecognizer {
          edgeWasEnabled = edge.isEnabled
          edge.isEnabled = false
        }
        return
      }
      detach()
    }
    private func uncover() {
      if let edgeWasEnabled { nav?.interactivePopGestureRecognizer?.isEnabled = edgeWasEnabled }
      edgeWasEnabled = nil
    }
    private func attach() {
      guard visible, driver == nil, let nav = navigationController, nav.viewControllers.count > 1,
        let owner = nav.topViewController, let host = owner.viewIfLoaded,
        view.isDescendant(of: host) else { return }
      didAttach(nav)
      // A page the system's zoom opened goes back by the zoom's own gestures.
      guard !CardZoom.systemZoom(owner) else { detach(); return }
      // One Back swipe per page: a second probe on the same page (a pager's inside a page that
      // has its own) would wait on the first while the first waits on it, and neither would run.
      if let holder = Self.claims.object(forKey: owner), holder !== self, holder.pan != nil { return }
      Self.claims.setObject(self, forKey: owner)
      if self.owner !== owner || pan == nil {
        detach()
        Self.claims.setObject(self, forKey: owner)
        self.nav = nav
        self.owner = owner
        let pan = UIPanGestureRecognizer(target: self, action: #selector(drag(_:)))
        pan.maximumNumberOfTouches = 1
        pan.delegate = self
        host.addGestureRecognizer(pan)
        self.pan = pan
      }
      if contentWasEnabled == nil, let content = nav.piliContentPopGesture {
        contentWasEnabled = content.isEnabled
        content.isEnabled = false
      }
    }
    func detach() {
      uncover()
      if let contentWasEnabled { nav?.piliContentPopGesture?.isEnabled = contentWasEnabled }
      contentWasEnabled = nil
      // Restore the shared recognizer before the next page appears. Keep our own pan
      // alive until UIKit finishes or cancels the interaction that it is driving.
      guard driver == nil else { return }
      if let pan { pan.view?.removeGestureRecognizer(pan) }
      pan = nil
      if let owner, Self.claims.object(forKey: owner) === self { Self.claims.removeObject(forKey: owner) }
      nav = nil
      owner = nil
    }
    fileprivate var hasActivePan: Bool { pan != nil }
    @MainActor fileprivate static let claims = NSMapTable<UIViewController, Probe>.weakToWeakObjects()
    private func sign(_ view: UIView) -> CGFloat {
      view.effectiveUserInterfaceLayoutDirection == .rightToLeft ? -1 : 1
    }
    private func atEdge(_ point: CGPoint, in host: UIView) -> Bool {
      (sign(host) > 0 ? point.x - host.bounds.minX : host.bounds.maxX - point.x) <= 32
    }
    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
      guard visible, let host = gesture.view, nav?.topViewController === owner else { return false }
      if atEdge(touch.location(in: host), in: host) { return true }
      if StackBackSwipe.isInteractiveControl(touch.view, in: host) { return false }
      // Away from the edge, a player keeps its sideways drags (seeking).
      return fullWidth && !BackSwipeExclusion.covers(touch.location(in: nil), in: host)
    }
    func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
      guard let pan = gesture as? UIPanGestureRecognizer, let host = pan.view,
        let nav, let owner, nav.topViewController === owner, nav.viewControllers.count > 1,
        !NavigationPopBlock.blocks(owner), !CardZoom.busy, !CardZoom.systemZoom(owner),
        nav.transitionCoordinator == nil, driver == nil, nav.presentedViewController == nil,
        owner.presentedViewController == nil else { return false }
      let velocity = pan.velocity(in: host)
      guard velocity.x * sign(host) > abs(velocity.y) else { return false }
      let moved = pan.translation(in: host), now = pan.location(in: host)
      let start = CGPoint(x: now.x - moved.x, y: now.y - moved.y)
      // As with the system's content swipe: a sideways list or pager that can still scroll back
      // takes the swipe; at its start, the swipe goes Back.
      return atEdge(start, in: host) || !StackBackSwipe.scrollsBack(at: start, in: host, rtl: sign(host) < 0)
    }
    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
      guard visible, driver == nil, !CardZoom.busy else { return false }
      if other === nav?.interactivePopGestureRecognizer || other === nav?.piliContentPopGesture { return true }
      if let lp = other as? UILongPressGestureRecognizer, lp.minimumPressDuration >= 0.25 { return false }
      guard let host = owner?.viewIfLoaded, let otherView = other.view else { return false }
      return otherView.isDescendant(of: host)
    }
    @objc private func drag(_ pan: UIPanGestureRecognizer) {
      guard let nav, let container = nav.viewIfLoaded else { return }
      let direction = sign(container)
      let translation = pan.translation(in: container)
      let progress = min(1, max(0, direction * translation.x / max(1, container.bounds.width)))
      switch pan.state {
      case .began:
        let transition = LeadingPopTransition()
        driver = transition
        let finger = pan.location(in: container)
        transition.begin(
          in: nav, rtl: direction < 0, touch: CGPoint(x: finger.x - translation.x, y: finger.y - translation.y)
        ) { [self] in
          driver = nil
          if let owner, nav.topViewController === owner { attach() } else { detach() }
        }
      case .changed:
        driver?.update(progress, translation: translation)
      case .ended:
        let velocity = pan.velocity(in: container), speed = velocity.x * direction
        // A page held under the finger (一镜到底) lets go sooner than one that slides, and its
        // progress is the fold's, on a phone's reach whatever the window's width.
        let folded = min(1, max(0, direction * translation.x / CardZoom.dragSpan(container.bounds.width)))
        let through = driver?.zooming == true
          ? speed > 300 || (folded >= 0.25 && speed > -200)
          : speed > 500 || (progress >= 0.4 && speed > -300)
        driver?.end(finish: through, velocity: velocity)
      case .failed, .cancelled:
        driver?.end(finish: false, velocity: .zero)
      default: break
      }
    }
  }

  @MainActor static func hasClaim(for owner: UIViewController) -> Bool {
    Probe.claims.object(forKey: owner)?.hasActivePan == true
  }
}

/// Universal left-edge & full-width swipe-back attached to every `PiliNavigationStack`'s
/// `UINavigationController`, ensuring Settings and all standard pushed pages always support
/// smooth interactive pop on iOS 26 while yielding to pages that install `LeadingEdgeNavigation`.
@MainActor final class StackBackSwipe: NSObject, UIGestureRecognizerDelegate {
  private weak var nav: UINavigationController?
  private var pan: UIPanGestureRecognizer?
  private var driver: LeadingPopTransition?

  init(nav: UINavigationController) {
    self.nav = nav
    super.init()
    let g = UIPanGestureRecognizer(target: self, action: #selector(drag(_:)))
    g.maximumNumberOfTouches = 1
    g.delaysTouchesBegan = false
    g.delegate = self
    nav.view.addGestureRecognizer(g)
    // Disable UIKit's built-in content-pop recognizer so it never deadlocks with StackBackSwipe
    // or steals drags from Settings sliders; interactivePopGestureRecognizer stays enabled for
    // system zoom pages and ReplyEdgeDismiss.
    nav.piliContentPopGesture?.isEnabled = false
    self.pan = g
  }

  static func isInteractiveControl(_ view: UIView?, in host: UIView) -> Bool {
    var current = view
    while let v = current, v !== host {
      if v is UISlider || v is UISwitch || v is UIStepper || v is UISegmentedControl
        || v is UITextField || v is UITextView {
        return true
      }
      current = v.superview
    }
    return false
  }

  static func scrollsBack(at point: CGPoint, in host: UIView, rtl: Bool) -> Bool {
    var view = host.hitTest(point, with: nil)
    while let current = view, current !== host {
      if let scroll = current as? UIScrollView, scroll.isScrollEnabled, scroll.panGestureRecognizer.isEnabled {
        let inset = scroll.adjustedContentInset
        let low = -inset.left, high = scroll.contentSize.width + inset.right - scroll.bounds.width
        if high > low + 1 {
          let x = scroll.contentOffset.x
          if rtl ? x < high - 1 : x > low + 1 { return true }
        }
      }
      view = current.superview
    }
    return false
  }

  private static func hasNestedPoppableNav(from view: UIView?, in host: UIView, excluding nav: UINavigationController) -> Bool {
    var current = view
    while let v = current, v !== host {
      if let childNav = v.next as? UINavigationController, childNav !== nav, childNav.viewControllers.count > 1 {
        return true
      }
      current = v.superview
    }
    return false
  }

  private static func webCanGoBack(from view: UIView?, in host: UIView) -> Bool {
    var current = view
    while let v = current, v !== host {
      if let web = v as? WKWebView, web.allowsBackForwardNavigationGestures, web.canGoBack {
        return true
      }
      current = v.superview
    }
    return false
  }

  private func sign(_ view: UIView) -> CGFloat {
    view.effectiveUserInterfaceLayoutDirection == .rightToLeft ? -1 : 1
  }

  private func atEdge(_ point: CGPoint, in host: UIView) -> Bool {
    (sign(host) > 0 ? point.x - host.bounds.minX : host.bounds.maxX - point.x) <= 34
  }

  private func isCoveredByModal(_ nav: UINavigationController) -> Bool {
    if nav.presentedViewController != nil || nav.topViewController?.presentedViewController != nil {
      return true
    }
    guard var top = nav.view.window?.rootViewController else { return false }
    while let presented = top.presentedViewController {
      top = presented
    }
    var cur: UIViewController? = nav
    while let vc = cur {
      if vc === top { return false }
      cur = vc.parent
    }
    return true
  }

  private func canHandleCurrentPage() -> (nav: UINavigationController, owner: UIViewController, host: UIView)? {
    guard let nav, let host = pan?.view, nav.viewControllers.count > 1,
      let owner = nav.topViewController,
      driver == nil, nav.transitionCoordinator == nil,
      !isCoveredByModal(nav),
      !owner.navigationItem.hidesBackButton,
      !LeadingEdgeNavigation.hasClaim(for: owner),
      !NavigationPopBlock.blocks(owner),
      !CardZoom.busy, !CardZoom.systemZoom(owner)
    else { return nil }
    return (nav, owner, host)
  }

  func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
    guard let (nav, _, host) = canHandleCurrentPage() else { return false }
    if Self.hasNestedPoppableNav(from: touch.view, in: host, excluding: nav) { return false }
    if Self.webCanGoBack(from: touch.view, in: host) { return false }
    if atEdge(touch.location(in: host), in: host) { return true }
    if Self.isInteractiveControl(touch.view, in: host) { return false }
    return !BackSwipeExclusion.covers(touch.location(in: nil), in: host)
  }

  func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
    guard let pan = gesture as? UIPanGestureRecognizer,
      let (_, _, host) = canHandleCurrentPage()
    else { return false }
    let velocity = pan.velocity(in: host)
    guard velocity.x * sign(host) > abs(velocity.y) else { return false }
    let moved = pan.translation(in: host), now = pan.location(in: host)
    let start = CGPoint(x: now.x - moved.x, y: now.y - moved.y)
    return atEdge(start, in: host) || !Self.scrollsBack(at: start, in: host, rtl: sign(host) < 0)
  }

  func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
    guard let (nav, owner, _) = canHandleCurrentPage() else { return false }
    if other === nav.interactivePopGestureRecognizer || other === nav.piliContentPopGesture {
      return true
    }
    if other.delegate is StackBackSwipe || other.delegate is LeadingEdgeNavigation.Probe {
      return false
    }
    // Keep true long-press context menus responsive, while still gating 0-duration press-highlight
    // recognizers so starting a back swipe never flashes an iOS 26 HDR cell highlight.
    if let lp = other as? UILongPressGestureRecognizer, lp.minimumPressDuration >= 0.25 {
      return false
    }
    guard let ownerView = owner.viewIfLoaded, let otherView = other.view else { return false }
    return otherView.isDescendant(of: ownerView)
  }

  @objc private func drag(_ pan: UIPanGestureRecognizer) {
    guard let nav, let container = nav.viewIfLoaded else { return }
    let direction = sign(container)
    let translation = pan.translation(in: container)
    let progress = min(1, max(0, direction * translation.x / max(1, container.bounds.width)))
    switch pan.state {
    case .began:
      let transition = LeadingPopTransition()
      driver = transition
      let finger = pan.location(in: container)
      transition.begin(
        in: nav, rtl: direction < 0, touch: CGPoint(x: finger.x - translation.x, y: finger.y - translation.y)
      ) { [weak self] in
        self?.driver = nil
      }
    case .changed:
      driver?.update(progress, translation: translation)
    case .ended:
      let velocity = pan.velocity(in: container), speed = velocity.x * direction
      let folded = min(1, max(0, direction * translation.x / CardZoom.dragSpan(container.bounds.width)))
      let through = driver?.zooming == true
        ? speed > 300 || (folded >= 0.25 && speed > -200)
        : speed > 350 || (progress >= 0.35 && speed > -250)
      driver?.end(finish: through, velocity: velocity)
    case .failed, .cancelled:
      driver?.end(finish: false, velocity: .zero)
    default: break
    }
  }
}

/// Where sideways drags belong to the content (a player's seeking), a page's full-width Back
/// swipe stands aside. A swipe from the screen's edge still goes Back, as the system's does.
struct BackSwipeExclusion: UIViewRepresentable {
  func makeUIView(context: Context) -> Marker { Marker() }
  func updateUIView(_ view: Marker, context: Context) {}
  @MainActor private static let markers = NSHashTable<Marker>.weakObjects()
  /// `point` is in window coordinates.
  @MainActor static func covers(_ point: CGPoint, in host: UIView) -> Bool {
    markers.allObjects.contains { marker in
      marker.window === host.window && !marker.isHidden && marker.isDescendant(of: host)
        && marker.convert(marker.bounds, to: nil).contains(point)
    }
  }
  final class Marker: UIView {
    override init(frame: CGRect) {
      super.init(frame: frame)
      isUserInteractionEnabled = false
      isAccessibilityElement = false
    }
    required init?(coder: NSCoder) { nil }
    override func didMoveToWindow() {
      super.didMoveToWindow()
      if window != nil { BackSwipeExclusion.markers.add(self) } else { BackSwipeExclusion.markers.remove(self) }
    }
  }
}
extension View {
  /// See `BackSwipeExclusion`.
  func backSwipeExclusion() -> some View { background(BackSwipeExclusion().accessibilityHidden(true)) }
}

/// While something inside the page that closes with a sideways swipe is open (a comment thread
/// panel in the video page), the page's back swipes stand aside: the swipe closes that, not the
/// page, as in the official client.
struct NavigationPopBlock: UIViewControllerRepresentable {
  let active: Bool
  @MainActor private static let owners = NSHashTable<UIViewController>.weakObjects()
  @MainActor static func blocks(_ owner: UIViewController) -> Bool { owners.contains(owner) }
  func makeUIViewController(context: Context) -> Probe { Probe() }
  func updateUIViewController(_ probe: Probe, context: Context) {
    probe.active = active
    probe.apply()
  }
  static func dismantleUIViewController(_ probe: Probe, coordinator: ()) { probe.release() }

  final class Probe: UIViewController {
    var active = false
    private var visible = false
    private weak var nav: UINavigationController?
    private weak var owner: UIViewController?
    private var native: Bool?, content: Bool?
    override func loadView() {
      view = UIView()
      view.isUserInteractionEnabled = false
    }
    override func viewDidAppear(_ animated: Bool) {
      super.viewDidAppear(animated)
      visible = true
      apply()
    }
    override func viewWillDisappear(_ animated: Bool) {
      super.viewWillDisappear(animated)
      visible = false
      release()
    }
    func apply() {
      guard active else { release(); return }
      guard visible, owner == nil, let nav = navigationController, let owner = nav.topViewController,
        let host = owner.viewIfLoaded, view.isDescendant(of: host) else { return }
      self.nav = nav
      self.owner = owner
      NavigationPopBlock.owners.add(owner)
      if let g = nav.interactivePopGestureRecognizer { native = g.isEnabled; g.isEnabled = false }
      if let g = nav.piliContentPopGesture { content = g.isEnabled; g.isEnabled = false }
    }
    func release() {
      if let owner { NavigationPopBlock.owners.remove(owner) }
      if let native { nav?.interactivePopGestureRecognizer?.isEnabled = native }
      if let content { nav?.piliContentPopGesture?.isEnabled = content }
      native = nil
      content = nil
      owner = nil
      nav = nil
    }
  }
}

/// Supply the animator and its interaction only for this pop. SwiftUI continues receiving the
/// navigation delegate callbacks that keep its stack in sync when the user finishes or cancels.
@MainActor final class LeadingPopTransition: NSObject, UINavigationControllerDelegate {
  private let interaction = UIPercentDrivenInteractiveTransition()
  private weak var original: UINavigationControllerDelegate?
  private var animator: UIViewControllerAnimatedTransitioning?
  /// Set for a page opened from a card: it goes back into the card under the finger (一镜到底),
  /// driving itself. Other pages slide, scrubbed by `interaction`.
  private var zoom: CardZoomTransition?
  var zooming: Bool { zoom != nil }

  func update(_ progress: CGFloat, translation: CGPoint) {
    if let zoom { zoom.drag(translation) } else { interaction.update(progress) }
  }
  func end(finish: Bool, velocity: CGPoint) {
    if let zoom { zoom.end(finish: finish, velocity: velocity) }
    else if finish { interaction.finish() }
    else { interaction.cancel() }
  }
  /// `touch` is where the finger went down, in the navigation controller's view.
  func begin(in nav: UINavigationController, rtl: Bool, touch: CGPoint, completion: @escaping () -> Void) {
    original = nav.delegate
    let outgoing = nav.topViewController
    let returning = nav.viewControllers.dropLast().last
    // Clear both outgoing touch-down highlights and returning row selection BEFORE starting the
    // interactive pop, so UIKit/SwiftUI never launches a scrubbed iOS 26 HDR highlight animation
    // inside `UIPercentDrivenInteractiveTransition`.
    let markedOutgoing = ListRowSelection.clearImmediately(in: outgoing)
    let markedReturning = ListRowSelection.clearImmediately(in: returning)
    zoom = outgoing.flatMap { CardZoom.interactivePop(from: $0, touch: touch, rtl: rtl) }
    animator = zoom ?? MotionAnimator(mode: rtl ? .fromLeft : .fromRight, opening: false)
    interaction.completionCurve = .easeOut
    nav.delegate = self
    let popped = nav.popViewController(animated: true)
    let back = popped != nil ? nav.topViewController : nil
    if let back { ListRowSelection.clearImmediately(in: back, extraMarked: markedReturning) }
    let finish = { [self, weak back, weak outgoing] in
      if nav.delegate === self { nav.delegate = original }
      if let back, nav.topViewController === back {
        ListRowSelection.sweepAfterPop(in: back, extraMarked: markedReturning)
      } else if let outgoing, nav.topViewController === outgoing {
        ListRowSelection.sweepAfterPop(in: outgoing, extraMarked: markedOutgoing)
      }
      completion()
    }
    if popped != nil, let transition = nav.transitionCoordinator,
      transition.animate(alongsideTransition: nil, completion: { _ in finish() }) { return }
    finish()
  }
  override func responds(to selector: Selector!) -> Bool {
    super.responds(to: selector) || original?.responds(to: selector) == true
  }
  override func forwardingTarget(for selector: Selector!) -> Any? {
    if original?.responds(to: selector) == true { return original }
    return super.forwardingTarget(for: selector)
  }
  func navigationController(_ nav: UINavigationController, animationControllerFor operation: UINavigationController.Operation,
    from fromVC: UIViewController, to toVC: UIViewController) -> UIViewControllerAnimatedTransitioning? {
    if operation == .pop { return animator }
    return original?.navigationController?(nav, animationControllerFor: operation, from: fromVC, to: toVC)
  }
  func navigationController(_ nav: UINavigationController,
    interactionControllerFor animation: UIViewControllerAnimatedTransitioning) -> UIViewControllerInteractiveTransitioning? {
    if animation === animator { return zoom.map { $0 as UIViewControllerInteractiveTransitioning } ?? interaction }
    return original?.navigationController?(nav, interactionControllerFor: animation)
  }
}
