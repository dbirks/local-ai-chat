import SwiftUI
import UIKit
import LACModels

/// Coloured tile for a model icon: `ModelIcon` + `ModelTileColor`, with an
/// optional `UIImage` for `.photo(assetID:)`.
///
/// Sizes: 26 pt in the composer chip, 32 pt in list rows, 64 pt in the
/// model editor. Corner radius is `size * 0.28` (continuous). The tile is
/// a filled surface, not glass, so it stays legible on glass
/// (research §2.6).
public struct ModelIconTile: View {
    public let icon: ModelIcon
    public let color: ModelTileColor
    public let photoImage: UIImage?
    public let size: CGFloat

    @Environment(\.colorScheme) private var colorScheme

    public init(
        icon: ModelIcon,
        color: ModelTileColor,
        photoImage: UIImage? = nil,
        size: CGFloat
    ) {
        self.icon = icon
        self.color = color
        self.photoImage = photoImage
        self.size = size
    }

    private var pair: (background: Color, foreground: Color) {
        ThemeColors.resolved(for: colorScheme).tilePair(for: color)
    }

    private var tileShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
    }

    public var body: some View {
        ZStack {
            tileShape.fill(pair.background)

            if case .photo = icon, let photoImage {
                Image(uiImage: photoImage)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size, height: size)
                    .clipShape(tileShape)
            } else {
                glyph
            }
        }
        .frame(width: size, height: size)
        .overlay {
            if case .photo = icon {
                // Pale photos must not vanish against a white card (research §2.6).
                tileShape.stroke(
                    ThemeColors.resolved(for: colorScheme).separator,
                    lineWidth: 1
                )
            }
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var glyph: some View {
        switch icon {
        case .robot:
            RobotGlyph()
                .frame(width: size * 0.72, height: size * 0.72)
                .foregroundStyle(pair.foreground)
        case .photo:
            // No image loaded yet: fall back to a camera glyph.
            Image(systemName: "camera")
                .font(.system(size: size * 0.55, weight: .semibold))
                .foregroundStyle(pair.foreground)
        default:
            if let symbol = icon.sfSymbolName {
                Image(systemName: symbol)
                    .font(.system(size: size * 0.55, weight: .semibold))
                    .foregroundStyle(pair.foreground)
            }
        }
    }
}
