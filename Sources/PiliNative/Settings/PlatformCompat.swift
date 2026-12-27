import SwiftUI
import UIKit

// The deployment target is iOS 26.0+. These helpers forward directly to the native iOS 26 APIs
// while keeping call sites uniform across the codebase.

extension View {
  /// Native `safeAreaBar` with scroll edge effect.
  func piliSafeAreaBar<Bar: View>(
    edge: VerticalEdge, spacing: CGFloat? = nil, @ViewBuilder content: () -> Bar
  ) -> some View {
    safeAreaBar(edge: edge, spacing: spacing, content: content)
  }
  /// Focus for the system search field.
  func piliSearchFocused(_ focus: FocusState<Bool>.Binding) -> some View {
    searchFocused(focus)
  }
  /// Hides the inline navigation title.
  func piliRemovingToolbarTitle() -> some View {
    toolbar(removing: .title)
  }
  /// On iOS 26+, the Liquid Glass tab bar handles its own material automatically.
  func piliTabBarBackground() -> some View {
    self
  }
  /// A navigation stack that lets its host's background show through.
  func piliClearNavigationBackground() -> some View {
    containerBackground(.clear, for: .navigation)
  }
  /// The tab bar's minimize-on-scroll behaviour.
  func piliTabBarMinimize(onScrollDown: Bool) -> some View {
    tabBarMinimizeBehavior(onScrollDown ? .onScrollDown : .never)
  }
}

extension UINavigationController {
  /// The full-width "swipe anywhere to go back" recognizer.
  var piliContentPopGesture: UIGestureRecognizer? {
    interactiveContentPopGestureRecognizer
  }
}

extension UIScrollView {
  func piliStopScrolling() {
    stopScrollingAndZooming()
  }
}

// MARK: Scroll geometry and phase

/// The parts of SwiftUI's `ScrollGeometry` the app reads, under the same names.
struct PiliScrollGeometry: Equatable {
  var contentOffset: CGPoint
  var contentSize: CGSize
  var contentInsets: EdgeInsets
  var containerSize: CGSize
  var visibleRect: CGRect
  init(_ g: ScrollGeometry) {
    contentOffset = g.contentOffset
    contentSize = g.contentSize
    contentInsets = g.contentInsets
    containerSize = g.containerSize
    visibleRect = g.visibleRect
  }
}

/// SwiftUI's `ScrollPhase`, under the same case names.
enum PiliScrollPhase: Equatable {
  case idle, tracking, interacting, decelerating, animating
  var isScrolling: Bool { self != .idle }
  init(_ p: ScrollPhase) {
    switch p {
    case .idle: self = .idle
    case .tracking: self = .tracking
    case .interacting: self = .interacting
    case .decelerating: self = .decelerating
    case .animating: self = .animating
    @unknown default: self = .idle
    }
  }
}

extension View {
  func piliOnScrollGeometryChange<T: Equatable>(
    for type: T.Type, of transform: @escaping (PiliScrollGeometry) -> T,
    action: @escaping (_ old: T, _ new: T) -> Void
  ) -> some View {
    onScrollGeometryChange(for: T.self) { transform(PiliScrollGeometry($0)) } action: { action($0, $1) }
  }
  func piliOnScrollPhaseChange(
    _ action: @escaping (_ old: PiliScrollPhase, _ new: PiliScrollPhase, _ geometry: PiliScrollGeometry) -> Void
  ) -> some View {
    onScrollPhaseChange { old, new, context in
      action(PiliScrollPhase(old), PiliScrollPhase(new), PiliScrollGeometry(context.geometry))
    }
  }
}
