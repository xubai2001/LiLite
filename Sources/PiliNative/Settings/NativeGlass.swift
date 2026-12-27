import SwiftUI

enum NativeGlass {
  /// Liquid Glass is natively available on all supported iOS 26+ targets.
  static let available = true
  /// Corner radius for content cards (thumbnails, panels) in the iOS 26+ design language.
  static let cardRadius: CGFloat = 18
  /// Corner radius for large grouped surfaces such as sheets' inner panels.
  static let panelRadius: CGFloat = 26
  /// Corner radius for small thumbnails and chips.
  static let thumbRadius: CGFloat = 10
}

/// Use the system optical material on the controls layer, keeping media and reading surfaces plain.
private struct NativeGlassSurface<S: Shape>: ViewModifier {
  let shape: S
  let interactive: Bool
  let tint: Color?
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
  @ViewBuilder func body(content: Content) -> some View {
    if reduceTransparency {
      content.background(.background, in: shape)
    } else {
      content.glassEffect(.regular.tint(tint).interactive(interactive), in: shape)
    }
  }
}

extension View {
  func piliGlass<S: Shape>(
    in shape: S, interactive: Bool = false, tint: Color? = nil,
    fallback: AnyShapeStyle = AnyShapeStyle(.regularMaterial)
  ) -> some View {
    modifier(NativeGlassSurface(shape: shape, interactive: interactive, tint: tint))
  }
  /// `.buttonStyle(.glass)` / `.glassProminent` on iOS 26+.
  @ViewBuilder func piliGlassButton(prominent: Bool = false) -> some View {
    if prominent { buttonStyle(.glassProminent) } else { buttonStyle(.glass) }
  }
  /// Hides the scroll edge effect for the specified edges.
  func piliScrollEdgeEffectHidden(_ hidden: Bool = true, for edges: Edge.Set = .all) -> some View {
    scrollEdgeEffectHidden(hidden, for: edges)
  }
}

/// A glass panel concentric with the display's corners.
struct ConcentricGlassPanel: ViewModifier {
  func body(content: Content) -> some View {
    content.glassEffect(
      .regular, in: ConcentricRectangle(corners: .concentric(minimum: .fixed(20)), isUniform: true))
  }
}

struct PiliGlassGroup<Content: View>: View {
  var spacing: CGFloat = 8
  @ViewBuilder var content: () -> Content
  var body: some View {
    GlassEffectContainer(spacing: spacing, content: content)
  }
}

/// Standard navigation/toolbars already adopt Liquid Glass. Do not replace their system material.
struct NativeNavigationBackground: ViewModifier {
  let black: Bool
  @ViewBuilder func body(content: Content) -> some View {
    if black {
      content.toolbarBackground(.black, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
    } else {
      content
    }
  }
}
