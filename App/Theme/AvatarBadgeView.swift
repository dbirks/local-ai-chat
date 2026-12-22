import SwiftUI

/// Circular initial avatar for sidebar chats, the Family Library card,
/// and member rows.
///
/// The owner gets the neutral `avatarOwner` fill with primary text;
/// members get a fill from the `memberAvatars` palette by `colorIndex`
/// (wrapping, negative-safe). Decorative: the adjacent name carries the
/// identity for VoiceOver.
public struct AvatarBadgeView: View {
    public let initials: String
    public let colorIndex: Int
    public let isOwner: Bool
    public let size: CGFloat

    @Environment(\.colorScheme) private var colorScheme

    public init(
        initials: String,
        colorIndex: Int = 0,
        isOwner: Bool = false,
        size: CGFloat = 22
    ) {
        self.initials = initials
        self.colorIndex = colorIndex
        self.isOwner = isOwner
        self.size = size
    }

    private var theme: ThemeColors { ThemeColors.resolved(for: colorScheme) }

    private var fill: Color {
        isOwner ? theme.avatarOwner : theme.memberAvatar(at: colorIndex)
    }

    private var glyphColor: Color {
        isOwner ? theme.textPrimary : theme.memberAvatarGlyph
    }

    private var displayInitials: String {
        String(initials.uppercased().prefix(2))
    }

    public var body: some View {
        ZStack {
            Circle().fill(fill)
            Text(displayInitials)
                .font(.system(size: max(9, size * 0.42), weight: .semibold))
                .foregroundStyle(glyphColor)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
