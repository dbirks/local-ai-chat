import SwiftUI

/// Standard Quiet Glass geometry constants (design/handoff, research §1.1).
public enum GlassTokens {
    public static let composerCornerRadius: CGFloat = 26
    public static let idleComposerHeight: CGFloat = 52
    public static let topButtonSize: CGFloat = 44
    public static let cardCornerRadius: CGFloat = 16
    public static let sheetCornerRadius: CGFloat = 34
    public static let chipHeight: CGFloat = 36
    /// Model icon tile sizes: chip / list row / model editor.
    public static let tileSizeChip: CGFloat = 26
    public static let tileSizeRow: CGFloat = 32
    public static let tileSizeEditor: CGFloat = 64
    /// Touch targets never go below this (research §1.1).
    public static let minimumTouchTarget: CGFloat = 44
}

/// Applies iOS 26 Liquid Glass to a floating control.
///
/// Uses native `.glassEffect(.regular)` (`.interactive()` when the control
/// takes input) so the iOS 27 clarity slider adapts automatically. When
/// Reduce Transparency is on, glass is swapped for a solid `groupedCard`
/// fill with a 1 pt `separator` border so text stays legible
/// (research §3.5). Deployment target is iOS 26, so no availability gate
/// is needed; the Reduce Transparency branch is the only fallback.
public struct QuietGlassSurfaceModifier<Shape: SwiftUI.Shape>: ViewModifier {
    let shape: Shape
    let interactive: Bool
    let tint: Color?

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme

    public func body(content: Content) -> some View {
        if reduceTransparency {
            content
                .background(ThemeColors.resolved(for: colorScheme).groupedCard, in: shape)
                .overlay {
                    shape.stroke(
                        ThemeColors.resolved(for: colorScheme).separator,
                        lineWidth: 1
                    )
                }
        } else {
            let baseGlass: Glass = interactive ? .regular.interactive() : .regular
            let resolvedGlass: Glass = tint.map { baseGlass.tint($0) } ?? baseGlass
            content.glassEffect(resolvedGlass, in: shape)
        }
    }
}

extension View {
    /// Quiet Glass surface in `shape`. `interactive` adds the interactive
    /// shimmer for controls; `tint` tints the glass when non-nil.
    public func quietGlassSurface(
        in shape: some Shape,
        interactive: Bool = false,
        tint: Color? = nil
    ) -> some View {
        modifier(QuietGlassSurfaceModifier(shape: shape, interactive: interactive, tint: tint))
    }
}
