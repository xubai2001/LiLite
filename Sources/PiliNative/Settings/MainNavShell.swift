import SwiftUI
import Observation
import UIKit

@MainActor final class PersonalPageAction: Equatable {
  var perform: (() -> Void)?
  static func == (lhs: PersonalPageAction, rhs: PersonalPageAction) -> Bool { lhs === rhs }
  func callAsFunction() { perform?() }
}
private struct ShellContextKey: EnvironmentKey { static let defaultValue: NavigationChrome? = nil }
private struct ProfileShortcutKey: EnvironmentKey { static let defaultValue: PersonalPageAction? = nil }
private struct ShellTabKey: EnvironmentKey { static let defaultValue: MainTab? = nil }
private struct HomeSearchCollapseKey: EnvironmentKey { static let defaultValue = false }
private struct SystemSearchTabKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
  var usesSystemSearchTab: Bool {
    get { self[SystemSearchTabKey.self] }
    set { self[SystemSearchTabKey.self] = newValue }
  }
  fileprivate var navChrome: NavigationChrome? {
    get { self[ShellContextKey.self] }
    set { self[ShellContextKey.self] = newValue }
  }
  var openPersonalPage: PersonalPageAction? {
    get { self[ProfileShortcutKey.self] }
    set { self[ProfileShortcutKey.self] = newValue }
  }
  /// A comparable handle rather than a fresh closure, so reading it never counts as a change
  /// (the channel bar re-rendered on every environment pass of the tab view).
  var scrollHomeChannelToTop: HomeChannelTopAction { HomeChannelTopAction(chrome: navChrome) }
  fileprivate var owningTab: MainTab? {
    get { self[ShellTabKey.self] }
    set { self[ShellTabKey.self] = newValue }
  }
  var collapseHomeSearch: Bool {
    get { self[HomeSearchCollapseKey.self] }
    set { self[HomeSearchCollapseKey.self] = newValue }
  }
}
/// One binding per column, made again only when that column's incoming route changes. A new
/// `Binding` on every render of the shell changed the environment of every column's navigation
/// stack, which then rebuilt its whole page on each tab switch.
@MainActor private final class IncomingLinks {
  private var values: [MainTab: IncomingRoute] = [:]
  private var setters: [MainTab: (IncomingRoute?) -> Void] = [:]
  private var made: [MainTab: (id: UUID?, binding: Binding<IncomingRoute?>)] = [:]
  func binding(_ tab: MainTab, value: IncomingRoute?, set: @escaping (IncomingRoute?) -> Void) -> Binding<IncomingRoute?> {
    values[tab] = value
    setters[tab] = set
    if let hit = made[tab], hit.id == value?.id { return hit.binding }
    let binding = Binding<IncomingRoute?>(
      get: { [unowned self] in self.values[tab] },
      set: { [unowned self] in self.setters[tab]?($0) })
    made[tab] = (value?.id, binding)
    return binding
  }
}

struct HomeChannelTopAction: Equatable {
  fileprivate weak var chrome: NavigationChrome?
  @MainActor func callAsFunction() {
    if chrome?.active == .home { chrome?.top(allowRefresh: false) }
  }
  static func == (a: Self, b: Self) -> Bool { a.chrome === b.chrome }
}
/// Drives animated expansion of the iOS 26 Liquid Glass Dock bar directly on `UITabBarController`.
///
/// Switching SwiftUI's `.tabBarMinimizeBehavior` flips `UITabBarController.tabBarMinimizeBehavior`
/// outside any UIKit animation block, causing an instant frame snap. Driving UIKit directly inside
/// a `.flushUpdates` spring animation — and falling back to a pixel-exact FLIP spring morph if
/// UIKit suppresses implicit animations in its setter — guarantees a smooth expand animation
/// matching the native shrink morph.
@MainActor private enum DockExpandAnimator {
  private struct Entry {
    weak var view: UIView?
    let frame: CGRect
    let alpha: CGFloat
    let hidden: Bool
    let animCount: Int
  }

  private struct Snapshot {
    var entries: [ObjectIdentifier: Entry] = [:]
    var leadingPillRect: CGRect?
    var barFrame: CGRect = .zero
    var barAnimCount = 0
  }

  private static var generation = 0

  static func cancelPending() {
    generation &+= 1
  }

  private static func layerAnimationCount(_ layer: CALayer) -> Int {
    var count = layer.animationKeys()?.count ?? 0
    if let sublayers = layer.sublayers {
      for sub in sublayers where sub.delegate == nil {
        count += sub.animationKeys()?.count ?? 0
      }
    }
    return count
  }

  private static func containsVisualEffectView(_ view: UIView) -> Bool {
    if view is UIVisualEffectView { return true }
    for sub in view.subviews {
      if containsVisualEffectView(sub) { return true }
    }
    return false
  }

  private static func capture(in bar: UITabBar, usePresentation: Bool) -> Snapshot {
    var snap = Snapshot()
    snap.barFrame = usePresentation ? (bar.layer.presentation()?.frame ?? bar.frame) : bar.frame
    snap.barAnimCount = layerAnimationCount(bar.layer)
    let barWidth = bar.bounds.width
    let barMidX = bar.bounds.midX
    let barHeight = bar.bounds.height
    let rtl = bar.effectiveUserInterfaceLayoutDirection == .rightToLeft

    func visit(_ view: UIView, depth: Int) {
      if depth > 0 {
        let frame = usePresentation ? (view.layer.presentation()?.frame ?? view.frame) : view.frame
        snap.entries[ObjectIdentifier(view)] = Entry(
          view: view,
          frame: frame,
          alpha: view.alpha,
          hidden: view.isHidden,
          animCount: layerAnimationCount(view.layer)
        )
        if depth <= 6, !view.isHidden, view.alpha > 0.05 {
          let rect = view.convert(view.bounds, to: bar)
          if rect.height >= 36, rect.height <= barHeight + 16,
             rect.width >= 36, rect.width < barWidth * 0.96 {
            let onLeadingSide = rtl ? rect.midX > barMidX : rect.midX < barMidX
            if onLeadingSide || rect.width > barWidth * 0.48 {
              if let existing = snap.leadingPillRect {
                if rect.width > existing.width { snap.leadingPillRect = rect }
              } else {
                snap.leadingPillRect = rect
              }
            }
          }
        }
      }
      guard depth < 6 else { return }
      for sub in view.subviews { visit(sub, depth: depth + 1) }
    }
    visit(bar, depth: 0)
    return snap
  }

  private static func hasNativeAnimation(
    on target: UIView, upTo bar: UITabBar, before: Snapshot, after: Snapshot
  ) -> Bool {
    var current: UIView? = target
    while let v = current {
      if v === bar {
        if after.barAnimCount > before.barAnimCount { return true }
        break
      }
      let id = ObjectIdentifier(v)
      let afterCount = after.entries[id]?.animCount ?? layerAnimationCount(v.layer)
      let beforeCount = before.entries[id]?.animCount ?? 0
      if afterCount > beforeCount { return true }
      current = v.superview
    }
    return false
  }

  static func expand(_ tabs: UITabBarController, reduce: Bool) {
    guard tabs.tabBarMinimizeBehavior != .never else { return }
    if #available(iOS 18, *), tabs.isTabBarHidden { return }
    generation &+= 1
    let ticket = generation
    let bar = tabs.tabBar
    let canAnimate = !reduce
      && bar.window != nil
      && !bar.isHidden
      && bar.alpha > 0.05
      && bar.bounds.width >= 120
      && bar.frame.minY > tabs.view.bounds.midY
    guard canAnimate else {
      tabs.tabBarMinimizeBehavior = .never
      tabs.updatePropertiesIfNeeded()
      tabs.view.layoutIfNeeded()
      bar.layoutIfNeeded()
      return
    }

    let before = capture(in: bar, usePresentation: true)

    // First try iOS 26's native UIKit animated property + layout flush on the bar only
    // (avoiding a synchronous full-screen feed relayout while the user is actively scrolling).
    UIView.animate(
      withDuration: 0.48,
      delay: 0,
      usingSpringWithDamping: 0.84,
      initialSpringVelocity: 0.35,
      options: [.allowUserInteraction, .beginFromCurrentState, .flushUpdates]
    ) {
      tabs.tabBarMinimizeBehavior = .never
      tabs.updatePropertiesIfNeeded()
      bar.setNeedsLayout()
      bar.layoutIfNeeded()
    }

    let after = capture(in: bar, usePresentation: false)
    if applyFlipMorphIfNeeded(in: bar, before: before, after: after) {
      return
    }

    // If UIKit deferred the tab bar relayout to the next RunLoop pass, catch it right after that pass.
    Task { @MainActor [weak tabs, weak bar] in
      await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
        DispatchQueue.main.async { cont.resume() }
      }
      guard generation == ticket, let tabs, let bar, tabs.tabBarMinimizeBehavior == .never else { return }
      let settled = capture(in: bar, usePresentation: false)
      _ = applyFlipMorphIfNeeded(in: bar, before: before, after: settled)
    }
  }

  /// Returns `true` if the bar has already transitioned (either animated natively by UIKit or
  /// via our FLIP spring morph), or `false` if layout has not updated yet.
  @discardableResult
  private static func applyFlipMorphIfNeeded(
    in bar: UITabBar, before: Snapshot, after: Snapshot
  ) -> Bool {
    // 1. Find matched subviews whose width expanded significantly (minimized circle -> full pill).
    var expandedCandidates: [(view: UIView, before: CGRect, after: CGRect)] = []
    for (id, afterEntry) in after.entries {
      guard let view = afterEntry.view,
            let beforeEntry = before.entries[id],
            !afterEntry.hidden, afterEntry.alpha > 0.05,
            beforeEntry.frame.width >= 24, afterEntry.frame.height >= 24,
            afterEntry.frame.width > beforeEntry.frame.width + 20,
            view.superview != nil
      else { continue }
      expandedCandidates.append((view, beforeEntry.frame, afterEntry.frame))
    }

    // Keep only outermost expanding containers so parent and child are never double-scaled.
    var morphTargets = expandedCandidates.filter { candidate in
      !expandedCandidates.contains { other in
        other.view !== candidate.view && candidate.view.isDescendant(of: other.view)
      }
    }

    // 2. Fallback if UIKit swapped the pill view instance instead of resizing it in place.
    if morphTargets.isEmpty,
       let beforePill = before.leadingPillRect,
       let afterPill = after.leadingPillRect,
       beforePill.width < bar.bounds.width * 0.5,
       afterPill.width > beforePill.width + 20 {
      var bestView: UIView?
      var bestDiff = CGFloat.greatestFiniteMagnitude
      for sub in bar.subviews where !sub.isHidden && sub.alpha > 0.05 {
        let r = sub.convert(sub.bounds, to: bar)
        let diff = abs(r.width - afterPill.width) + abs(r.midX - afterPill.midX)
        if diff < bestDiff, r.width > beforePill.width + 20 {
          bestDiff = diff
          bestView = sub
        }
      }
      if let target = bestView {
        let beforeInSuper = target.superview.map { bar.convert(beforePill, to: $0) } ?? beforePill
        morphTargets = [(target, beforeInSuper, target.frame)]
      }
    }

    // 3. Last-resort fallback if the UITabBar frame itself grew horizontally.
    if morphTargets.isEmpty,
       before.barFrame.width >= 36,
       after.barFrame.width > before.barFrame.width + 20 {
      morphTargets = [(bar, before.barFrame, after.barFrame)]
    }

    guard !morphTargets.isEmpty else { return false }

    // If UIKit already attached a native CoreAnimation to any expanding pill, let Apple's native
    // Liquid Glass morph play untouched.
    if morphTargets.contains(where: { hasNativeAnimation(on: $0.view, upTo: bar, before: before, after: after) }) {
      return true
    }

    // 4. Newly revealed non-glass tab items/labels fade in smoothly while the pill springs open.
    // Never animate alpha on a UIVisualEffectView (breaks Liquid Glass refraction).
    var fadeCandidates: [(view: UIView, targetAlpha: CGFloat)] = []
    for (id, afterEntry) in after.entries {
      guard let view = afterEntry.view,
            !afterEntry.hidden, afterEntry.alpha > 0.05,
            afterEntry.frame.width >= 8, afterEntry.frame.height >= 8,
            !containsVisualEffectView(view)
      else { continue }
      let wasInvisible: Bool
      if let prev = before.entries[id] {
        wasInvisible = prev.hidden || prev.alpha < 0.05 || prev.frame.width < 2 || prev.frame.height < 2
      } else {
        wasInvisible = true
      }
      guard wasInvisible else { continue }
      // Never fade out the glass morph container itself or its ancestors.
      let protectsContainer = morphTargets.contains { target in
        target.view === view || target.view.isDescendant(of: view)
      }
      if !protectsContainer {
        fadeCandidates.append((view, afterEntry.alpha))
      }
    }
    let fadeIns = fadeCandidates.filter { candidate in
      !fadeCandidates.contains { other in
        other.view !== candidate.view && candidate.view.isDescendant(of: other.view)
      }
    }

    let rtl = bar.effectiveUserInterfaceLayoutDirection == .rightToLeft
    UIView.performWithoutAnimation {
      for target in morphTargets {
        let bf = target.before, af = target.after
        let sx = max(0.28, min(1.0, bf.width / max(1, af.width)))
        let sy = max(0.82, min(1.0, bf.height / max(1, af.height)))
        let scaledW = af.width * sx
        let dx = rtl ? (bf.maxX - scaledW / 2) - af.midX : (bf.minX + scaledW / 2) - af.midX
        let dy = bf.midY - af.midY
        target.view.transform = CGAffineTransform(translationX: dx, y: dy).scaledBy(x: sx, y: sy)
      }
      for item in fadeIns {
        item.view.alpha = 0
      }
    }

    UIView.animate(
      withDuration: 0.46,
      delay: 0,
      usingSpringWithDamping: 0.82,
      initialSpringVelocity: 0.4,
      options: [.allowUserInteraction, .beginFromCurrentState]
    ) {
      for target in morphTargets { target.view.transform = .identity }
      for item in fadeIns { item.view.alpha = item.targetAlpha }
    } completion: { finished in
      guard finished else { return }
      for target in morphTargets { target.view.transform = .identity }
      for item in fadeIns { item.view.alpha = item.targetAlpha }
    }
    return true
  }
}

@MainActor @Observable private final class NavigationChrome {
  private(set) var visible: [MainTab: Bool] = [:]
  private(set) var fraction = 1.0
  /// Tracks whether we temporarily expanded the iOS 26 Dock on a downward swipe.
  @ObservationIgnored private var dockExpanded = false
  @ObservationIgnored private weak var tabController: UITabBarController?
  @ObservationIgnored private var owners: [MainTab: UUID] = [:]
  @ObservationIgnored var listen = false
  @ObservationIgnored var collapseBottom = false
  @ObservationIgnored var reduce = false
  @ObservationIgnored var mode = NavigationHideMode.sync
  @ObservationIgnored var active = MainTab.home
  @ObservationIgnored private var mounted: [MainTab: WeakView] = [:]
  @ObservationIgnored private var touched: [MainTab: WeakView] = [:]
  @ObservationIgnored var reselect = RootTabReselect()
  private final class WeakView {
    weak var value: UIView?
    init(_ view: UIView) { value = view }
  }
  func attach(_ controller: UITabBarController) {
    if tabController !== controller {
      tabController = controller
    }
    syncDockBehavior()
  }
  func syncDockBehavior() {
    guard let tabs = tabController else { return }
    let target: UITabBarController.MinimizeBehavior = (collapseBottom && !dockExpanded) ? .onScrollDown : .never
    if tabs.tabBarMinimizeBehavior != target {
      tabs.tabBarMinimizeBehavior = target
    }
  }
  private func expandDockAnimated() {
    guard collapseBottom, !dockExpanded else { return }
    dockExpanded = true
    if let tabs = tabController {
      DockExpandAnimator.expand(tabs, reduce: reduce)
    }
  }
  private func rearmDockMinimize() {
    guard dockExpanded else { return }
    dockExpanded = false
    DockExpandAnimator.cancelPending()
    if let tabs = tabController, collapseBottom, tabs.tabBarMinimizeBehavior != .onScrollDown {
      tabs.tabBarMinimizeBehavior = .onScrollDown
    }
  }
  func mount(_ view: UIView, for tab: MainTab) { mounted[tab] = WeakView(view) }
  func show(_ t: MainTab, _ token: UUID) {
    owners[t] = token
    let returningToRoot = visible[t] == false
    if visible[t] != true { visible[t] = true }
    if active == t { reset(keepExpanded: returningToRoot) }
  }
  func leave(_ t: MainTab, _ token: UUID) {
    guard owners[t] == token else { return }
    visible[t] = false
  }
  func reset(keepExpanded: Bool = false) {
    if fraction != 1 { fraction = 1 }
    dockTravel = 0
    // Keep the iOS 26 Dock expanded when returning to a tab root (e.g. popping back from Settings
    // to a scrolled-down "我的" page), re-arming minimize-on-scroll on the next downward scroll.
    dockExpanded = keepExpanded && collapseBottom
    DockExpandAnimator.cancelPending()
    syncDockBehavior()
  }
  @ObservationIgnored private var travel: CGFloat = 0
  @ObservationIgnored private var dockTravel: CGFloat = 0
  /// The header follows the finger at a calm rate after a small dead zone (so small
  /// corrections never twitch it). Only the release needs a settling animation.
  func drag(_ t: MainTab, delta: CGFloat, top: Bool, scroll: UIScrollView) {
    guard t == active, visible[t] == true else { return }
    let isPageWide = mounted[t]?.value.map { scroll.bounds.width >= $0.bounds.width * 0.45 } ?? true
    if isPageWide, touched[t]?.value !== scroll { touched[t] = WeakView(scroll) }
    guard delta.isFinite else { return }
    if collapseBottom {
      if top {
        dockTravel = 0
        rearmDockMinimize()
      } else {
        if delta != 0, (delta > 0) != (dockTravel > 0) { dockTravel = 0 }
        dockTravel += delta
        if dockTravel < -10 {
          expandDockAnimated()
        } else if dockTravel > 10 {
          rearmDockMinimize()
        }
      }
    }
    guard listen else { return }
    if top {
      travel = 0
      settle(1)
      return
    }
    if delta != 0, (delta > 0) != (travel > 0) { travel = 0 }
    travel += delta
    guard abs(travel) > 14 else { return }
    if mode == .instant || reduce {
      settle(travel > 0 ? 0 : 1)
      return
    }
    let v = max(0, min(1, fraction - Double(delta) / 96))
    guard v != fraction else { return }
    fraction = v
  }
  func release(_ t: MainTab, velocity: CGFloat) {
    guard t == active, visible[t] == true else { return }
    if collapseBottom {
      dockTravel = 0
      if velocity < -180 {
        expandDockAnimated()
      } else if velocity > 240 {
        rearmDockMinimize()
      }
    }
    guard listen else { return }
    travel = 0
    guard fraction > 0, fraction < 1 else { return }
    let target: Double = velocity > 260 ? 0 : velocity < -260 ? 1 : (fraction < 0.5 ? 0 : 1)
    settle(target)
  }
  private func settle(_ value: Double) {
    guard fraction != value else { return }
    withAnimation(reduce ? nil : .smooth(duration: 0.3)) { fraction = value }
  }
  @ObservationIgnored private var lastTopUptime: TimeInterval = -Double.infinity
  func top(allowRefresh: Bool = true) {
    let now = ProcessInfo.processInfo.systemUptime
    guard now - lastTopUptime >= 0.25 else { return }
    guard visible[active] == true, let root = mounted[active]?.value, root.window != nil else {
      return
    }
    let scroll =
      (touched[active]?.value as? UIScrollView).flatMap {
        $0.bounds.width >= root.bounds.width * 0.45 && NavScrollAttachment.visible($0, in: root)
          ? $0 : nil
      }
      ?? NavScrollAttachment.primaryScroll(in: root)
    guard let s = scroll else { return }
    lastTopUptime = now
    let leadingY = -s.adjustedContentInset.top
    let wasAtTop = s.contentOffset.y <= leadingY + 1
    s.setContentOffset(CGPoint(x: s.contentOffset.x, y: leadingY), animated: !reduce)
    var refreshed = false
    if allowRefresh, reselect.shouldRefresh(active, atTop: wasAtTop, now: now) {
      if NativePullRefresh.repeatTab(on: s) {
        refreshed = true
      } else if let ui = s.refreshControl, !ui.isRefreshing {
        UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.9)
        ui.sendActions(for: .valueChanged)
        refreshed = true
      }
    }
    if !refreshed && !wasAtTop {
      UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.7)
    }
    reset()
  }
}

private struct TabRootMarker: ViewModifier {
  let tab: MainTab
  @Environment(\.navChrome) private var chrome
  @Environment(\.owningTab) private var owner
  @State private var token = UUID()
  func body(content: Content) -> some View {
    content.background {
      if let chrome, owner == tab {
        NavScrollAttachment(
          mounted: { chrome.mount($0, for: tab) },
          onTabBar: { chrome.attach($0) },
          change: { delta, top, scroll in
            chrome.drag(tab, delta: delta, top: top, scroll: scroll)
          },
          ended: { velocity in chrome.release(tab, velocity: velocity) }
        )
        .allowsHitTesting(false)
      }
    }.onAppear { if owner == tab { chrome?.show(tab, token) } }
      .onDisappear { if owner == tab { chrome?.leave(tab, token) } }
  }
}
extension View {
  func piliTabRoot(_ tab: MainTab) -> some View { modifier(TabRootMarker(tab: tab)) }
  func homeSearchMotion(travel: CGFloat) -> some View { modifier(HomeSearchMotion(travel: travel)) }
  func homeSearchControls() -> some View { modifier(HomeSearchControls()) }
}
private struct HomeSearchMotion: ViewModifier {
  @Environment(\.navChrome) private var chrome
  let travel: CGFloat
  func body(content: Content) -> some View {
    content.offset(y: -travel * (1 - (chrome?.fraction ?? 1)))
  }
}
private struct HomeSearchControls: ViewModifier {
  @Environment(\.navChrome) private var chrome
  @Environment(\.collapseHomeSearch) private var enabled
  func body(content: Content) -> some View {
    let fraction = chrome?.fraction ?? 1
    let accessible = !enabled || fraction > 0.65
    // The folded row slides up under the status bar, which is glass now: fade it out on the way.
    content.opacity(enabled ? min(1, max(0, (fraction - 0.25) / 0.6)) : 1)
      .allowsHitTesting(accessible).accessibilityHidden(!accessible)
  }
}

/// Like the original, the main columns are a tab bar unless 改用侧边栏 (`useSideBar`) is on: on iPad
/// and other wide windows a tab bar at the top, as in the App Store, so a sidebar never takes the
/// place of a page's back button. With the setting on, the sidebar is the default only in
/// landscape (as in Files and Mail); portrait keeps the tab bar. Rotating changes only the default
/// placement, never this view's identity.
private struct AdaptiveTabStyle: ViewModifier {
  let sidebar: Bool, landscape: Bool
  @ViewBuilder func body(content: Content) -> some View {
    if #available(iOS 18, *) {
      if sidebar {
        content.tabViewStyle(.sidebarAdaptable)
          .defaultAdaptableTabBarPlacement(landscape ? .sidebar : .tabBar)
      } else {
        content.tabViewStyle(.tabBarOnly)
      }
    } else {
      content
    }
  }
}
struct MainNavShell: View {
  let layout: NavigationLayout
  @Binding var active: MainTab
  @Binding var incoming: [MainTab: IncomingRoute]
  @EnvironmentObject private var accounts: AccountContext
  @EnvironmentObject private var indicators: UnreadIndicators
  @AppStorage("badge.dynamicMode") private var dynBadge = 2
  @AppStorage("badge.messageMode") private var msgBadge = 2
  private func badge(_ tab: MainTab) -> Text? {
    let m = tab == .mine
    if !m && tab != .dynamics { return nil }
    return UnreadTotals.label(
      indicators.count(for: accounts.state.active, messages: m), mode: m ? msgBadge : dynBadge
    ).map { Text(verbatim: $0) }
  }
  @State private var chrome = NavigationChrome()
  @State private var links = IncomingLinks()
  /// 改用侧边栏 is read once: the two tab view styles are different views, so switching them
  /// while running would rebuild every column and drop its navigation (the settings page the
  /// switch was made on included). It applies from the next launch.
  @State private var sidebar = NavigationLayout.current().sidebar
  @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
  @Environment(\.accessibilityReduceMotion) private var reduce
  enum Shortcut: Int, Identifiable {
    case search, profile, agent
    var id: Self { self }
  }
  /// A tab change made from inside a page (the home avatar opening 我的) dissolves instead of
  /// cutting: a snapshot of the window is laid over the switch and faded out.
  @MainActor enum TabCrossfade {
    static func run(_ change: () -> Void) {
      let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
      let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
      guard let window = scene?.windows.first(where: \.isKeyWindow),
        let cover = window.snapshotView(afterScreenUpdates: false)
      else { change(); return }
      cover.frame = window.bounds
      cover.isUserInteractionEnabled = false
      window.addSubview(cover)
      change()
      UIView.animate(withDuration: 0.3, delay: 0.03, options: [.curveEaseOut, .allowUserInteraction]) {
        cover.alpha = 0
        cover.transform = CGAffineTransform(scaleX: 0.985, y: 0.985)
      } completion: { _ in cover.removeFromSuperview() }
    }
  }
  @State private var shortcut: Shortcut?
  @State private var personalPageAction = PersonalPageAction()
  /// Content tabs in the user's order; search always uses the system search tab role.
  private var contentTabs: [MainTab] { layout.tabs.filter { $0 != .search } }
  var body: some View {
    let collapseSearch = layout.collapseTop && !voiceOver
    let _ = {
      personalPageAction.perform = {
        if layout.tabs.contains(.mine) { TabCrossfade.run { select(.mine) } } else { shortcut = .profile }
      }
    }()
    tabs(collapseSearch: collapseSearch)
    .environment(\.navChrome, chrome)
    .environment(\.usesSystemSearchTab, layout.tabs.contains(.search))
    .environment(\.openPersonalPage, personalPageAction)
    .onChange(of: incoming[active]?.id) { _, id in if id != nil { shortcut = nil } }
    .onChange(of: active, initial: true) { old, value in
      if old != value, UserDefaults.standard.object(forKey: "ui.tabHaptics") as? Bool ?? true {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
      }
      chrome.reselect = RootTabReselect()
      chrome.active = value
      chrome.reset()
    }
    .onChange(of: "\(layout.collapseTop):\(layout.collapseBottom):\(voiceOver):\(reduce)", initial: true) { _, _ in
      chrome.listen = !voiceOver && layout.collapseTop
      chrome.collapseBottom = !voiceOver && layout.collapseBottom
      chrome.mode = .sync
      chrome.reduce = reduce
      chrome.reset()
    }
    .background {
      // ⌘1… and ⌘F live in the app's 前往 menu; without a search column ⌘F opens search here.
      if !layout.tabs.contains(.search) {
        Button("搜索") { shortcut = .search }.keyboardShortcut("f", modifiers: .command)
          .frame(width: 0, height: 0).clipped().accessibilityHidden(true)
      }
      if !layout.directBack, let first = layout.tabs.first, first != active {
        Button("返回首个栏目") { select(first) }.keyboardShortcut(.escape, modifiers: [])
          .frame(width: 0, height: 0).clipped().accessibilityHidden(true)
      }
    }
    .piliSheet(item: $shortcut) { shortcut in
      Group {
        switch shortcut {
        case .search: SearchView(standalone: true)
        case .profile: ProfileView()
        case .agent: NavigationStack { AgentChatView() }
        }
      }.environment(\.navChrome, nil).environment(\.owningTab, nil)
        .presentationDragIndicator(.visible)
    }
  }
  private var tabSelection: Binding<MainTab> {
    Binding(
      get: { active },
      set: { next in
        if next == active {
          chrome.top()
        } else {
          active = next
        }
      }
    )
  }
  /// iOS 18+: `Tab` values with the search role (its own button) and the adaptive sidebar.
  /// iOS 17: the classic tab items, search last.
  @ViewBuilder private func tabs(collapseSearch: Bool) -> some View {
    if #available(iOS 18, *) {
      TabView(selection: tabSelection) {
        ForEach(contentTabs) { tab in
          Tab(tab.title, systemImage: tab.icon, value: tab) {
            root(tab, collapseSearch: collapseSearch)
          }.badge(badge(tab))
        }
        if layout.tabs.contains(.search) {
          Tab(MainTab.search.title, systemImage: MainTab.search.icon, value: MainTab.search, role: .search) {
            root(.search, collapseSearch: false)
          }
        }
      }
      // Only read the orientation when it matters, so turning the device (e.g. into fullscreen
      // video) never re-evaluates the whole shell.
      .modifier(AdaptiveTabStyle(sidebar: sidebar, landscape: sidebar && WindowCanvas.shared.landscape))
    } else {
      TabView(selection: tabSelection) {
        ForEach(contentTabs) { tab in
          root(tab, collapseSearch: collapseSearch)
            .tabItem { Label(tab.title, systemImage: tab.icon) }
            .tag(tab)
            .badge(badge(tab))
        }
        if layout.tabs.contains(.search) {
          root(.search, collapseSearch: false)
            .tabItem { Label(MainTab.search.title, systemImage: MainTab.search.icon) }
            .tag(MainTab.search)
        }
      }
    }
  }
  private func root(_ tab: MainTab, collapseSearch: Bool) -> some View {
    // Each column's page only re-renders for its own state and environment: its `@AppStorage`
    // fields never compare equal, so every switch of tab rebuilt every column's page.
    StableContent(key: tab) { tab.screen }.equatable()
      .environment(\.incomingTabLink, links.binding(tab, value: incoming[tab]) { incoming[tab] = $0 })
      .environment(\.activeCatalogPage, active == tab)
      .environment(\.preparedCatalogPage, active == tab)
      .environment(\.owningTab, tab)
      .environment(\.collapseHomeSearch, tab == .home && collapseSearch)
      .background {
        NativeTabReselect(
          tab: tab,
          onTabBarController: { chrome.attach($0) },
          onLongPress: { shortcut = .agent }
        ) { selected in
          if chrome.active == selected { chrome.top() }
        }.frame(width: 0, height: 0).allowsHitTesting(false).accessibilityHidden(true)
      }
  }
  private func select(_ t: MainTab) {
    TouchFeedback.light()
    guard t != active else {
      chrome.top()
      chrome.reset()
      return
    }
    active = t
  }
}
