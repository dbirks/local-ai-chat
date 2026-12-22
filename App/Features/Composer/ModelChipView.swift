import SwiftUI
import LACModels

/// Compact model identity used in the focused composer toolbar.
public struct ModelChipView: View {
    let model: ResolvedModel
    let isInteractive: Bool
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    public init(
        model: ResolvedModel,
        isInteractive: Bool,
        action: @escaping () -> Void
    ) {
        self.model = model
        self.isInteractive = isInteractive
        self.action = action
    }

    private var theme: ThemeColors { ThemeColors.resolved(for: colorScheme) }

    public var body: some View {
        if isInteractive {
            Button(action: action) {
                chipContent
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Model: \(model.displayName). Change model")
            .accessibilityHint("Opens model menu")
            .accessibilityIdentifier("composer-model-chip")
        } else {
            chipContent
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Model: \(model.displayName)")
                .accessibilityIdentifier("composer-model-chip")
        }
    }

    private var chipContent: some View {
        HStack(spacing: 7) {
            ModelIconTile(
                icon: model.icon,
                color: model.color,
                size: GlassTokens.tileSizeChip
            )

            Text(model.displayName)
                .font(Typography.secondary)
                .fontWeight(.medium)
                .lineLimit(1)
                .truncationMode(.tail)

            if isInteractive {
                Image(systemName: "chevron.down")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(theme.textSecondary)
            }
        }
        .foregroundStyle(theme.textPrimary)
        .padding(.leading, 5)
        .padding(.trailing, 10)
        .frame(height: GlassTokens.chipHeight)
        .frame(maxWidth: 190, alignment: .leading)
        .background(theme.raisedFillAlpha, in: .capsule)
    }
}
