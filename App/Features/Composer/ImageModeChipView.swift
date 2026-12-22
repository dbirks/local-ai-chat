import SwiftUI

/// The floating mode indicator shown above the composer while generating images.
public struct ImageModeChipView: View {
    let onExit: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    public init(onExit: @escaping () -> Void) {
        self.onExit = onExit
    }

    private var theme: ThemeColors { ThemeColors.resolved(for: colorScheme) }

    public var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "photo")
                .font(.system(size: 16, weight: .semibold))

            Text("Create image")
                .font(Typography.secondary)
                .fontWeight(.semibold)

            Button(action: onExit) {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 28, height: 28)
                    .background(theme.raisedFillAlpha, in: .circle)
                    .overlay {
                        Circle().stroke(theme.separator, lineWidth: 1)
                    }
            }
            .frame(width: GlassTokens.minimumTouchTarget, height: GlassTokens.minimumTouchTarget)
            .buttonStyle(.plain)
            .accessibilityLabel("Leave image mode")
        }
        .foregroundStyle(theme.textPrimary)
        .padding(.leading, 12)
        .padding(.trailing, 4)
        .frame(height: GlassTokens.chipHeight)
        .quietGlassSurface(in: .capsule, interactive: true)
    }
}
