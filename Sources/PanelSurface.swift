import SwiftUI

struct PanelSurface: View {
  let liquidGlass: Bool
  var cornerRadius: CGFloat = 20
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
  @Environment(\.colorScheme) private var colorScheme

  var body: some View {
    Group {
      #if FOCALWISP_LIQUID_GLASS
        if #available(macOS 26.0, *), liquidGlass, !reduceTransparency {
          let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
          let tint = colorScheme == .dark ? Color.black : Color.white
          shape.fill(.clear)
            .glassEffect(.clear.tint(tint.opacity(0.55)), in: shape)
            .background(shape.fill(tint.opacity(0.35)))
        } else {
          fallback
        }
      #else
        fallback
      #endif
    }.allowsHitTesting(false)
  }

  private var fallback: some View {
    QuickPanelBackdrop(cornerRadius: cornerRadius)
      .overlay(QuickPanelBorder(cornerRadius: cornerRadius))
  }
}
