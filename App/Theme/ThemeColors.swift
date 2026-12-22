import SwiftUI
import LACModels

// MARK: - Hex construction (file-private)

extension Color {
    /// Builds a color from a 0xRRGGBB literal. Private to this file so other
    /// theme files cannot collide with a shared helper.
    fileprivate init(hex: UInt32, alpha: Double = 1) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0,
            opacity: alpha
        )
    }
}

/// Quiet Glass semantic palette, resolved from the active `ColorScheme`.
///
/// Dark is the hero design (design/handoff); light is the semantic mapping
/// from docs/research/09-ux-polish-motion-a11y.md §2. `liveVoiceBackground`
/// is always dark in both modes. Never hard-code a hex in a view — read a
/// token from here instead.
public struct ThemeColors: Sendable {
    public let scheme: ColorScheme

    public init(colorScheme: ColorScheme) {
        self.scheme = colorScheme
    }

    public static func resolved(for colorScheme: ColorScheme) -> ThemeColors {
        ThemeColors(colorScheme: colorScheme)
    }

    private var isDark: Bool { scheme == .dark }

    // MARK: Surfaces

    public var background: Color { isDark ? Color(hex: 0x0E0F11) : Color(hex: 0xF7F7F8) }

    /// Always dark, in both modes (research §2.1).
    public var liveVoiceBackground: Color { Color(hex: 0x050506) }

    public var sidebarBackground: Color { isDark ? Color(hex: 0x16171A) : Color(hex: 0xEDEEF0) }

    public var groupedCard: Color { isDark ? Color(hex: 0x1C1D20) : Color(hex: 0xFFFFFF) }

    /// Sheet surface. `sheetBackground` is the task-facing name.
    public var sheetBackground: Color { isDark ? Color(hex: 0x18191C) : Color(hex: 0xF2F2F4) }
    public var sheet: Color { sheetBackground }

    public var sheetCard: Color { isDark ? Color(hex: 0x222327) : Color(hex: 0xFFFFFF) }

    public var raisedFill: Color { isDark ? Color(hex: 0x26282C) : Color(hex: 0xEDEEF0) }

    public var raisedFillAlpha: Color {
        isDark ? Color(hex: 0xFFFFFF, alpha: 0.08) : Color(hex: 0x000000, alpha: 0.05)
    }

    public var codeBlock: Color { isDark ? Color(hex: 0x17181B) : Color(hex: 0xF2F2F4) }
    public var codeBlockBorder: Color { isDark ? Color(hex: 0x23252A) : Color(hex: 0xD9DADE) }
    public var imageCard: Color { isDark ? Color(hex: 0x1B1D22) : Color(hex: 0xFFFFFF) }
    public var searchField: Color { isDark ? Color(hex: 0x24262A) : Color(hex: 0xFFFFFF) }
    public var segmentedTrack: Color { isDark ? Color(hex: 0x24262A) : Color(hex: 0xEDEEF0) }
    public var segmentedSelected: Color { isDark ? Color(hex: 0x45474D) : Color(hex: 0xFFFFFF) }
    public var switchTrackOff: Color { isDark ? Color(hex: 0x3A3C42) : Color(hex: 0xD9DADE) }
    public var grabber: Color { isDark ? Color(hex: 0x4A4C52) : Color(hex: 0xC7C8CD) }

    public var separator: Color { isDark ? Color(hex: 0x2A2C31) : Color(hex: 0xD9DADE) }
    public var hairlineOnGlass: Color {
        isDark ? Color(hex: 0xFFFFFF, alpha: 0.12) : Color(hex: 0x000000, alpha: 0.08)
    }
    public var topHighlightOnGlass: Color {
        isDark ? Color(hex: 0xFFFFFF, alpha: 0.16) : Color(hex: 0xFFFFFF, alpha: 0.65)
    }
    public var glassShadow: Color {
        isDark ? Color(hex: 0x000000, alpha: 0.4) : Color(hex: 0x000000, alpha: 0.12)
    }
    public var avatarOwner: Color { isDark ? Color(hex: 0x3A3C42) : Color(hex: 0xD9DADE) }
    public var focusRing: Color { isDark ? Color(hex: 0xF2F2F4) : Color(hex: 0x1C1D20) }

    // MARK: Text

    public var textPrimary: Color { isDark ? Color(hex: 0xF2F2F4) : Color(hex: 0x1C1D20) }
    public var textSecondary: Color { isDark ? Color(hex: 0xA6A8AE) : Color(hex: 0x5A5C63) }
    /// Captions on `background` only — never on a card, sheet, or glass
    /// (research §2.3: drops below 4.5:1 on cards).
    public var textTertiary: Color { isDark ? Color(hex: 0x8E9097) : Color(hex: 0x6E7076) }

    // MARK: Primary action (polarity inverts in light)

    public var primaryActionBackground: Color { isDark ? Color(hex: 0xF2F2F4) : Color(hex: 0x0E0F11) }
    public var primaryActionForeground: Color { isDark ? Color(hex: 0x0E0F11) : Color(hex: 0xF2F2F4) }
    public var primaryActionFill: Color { primaryActionBackground }
    public var primaryActionGlyph: Color { primaryActionForeground }
    public var primaryActionPressed: Color { isDark ? Color(hex: 0xD9DADE) : Color(hex: 0x2A2C31) }
    public var primaryActionDisabled: Color {
        isDark ? Color(hex: 0xFFFFFF, alpha: 0.25) : Color(hex: 0x000000, alpha: 0.18)
    }

    // MARK: Status

    public var statusOK: Color { isDark ? Color(hex: 0x34C759) : Color(hex: 0x067647) }
    public var statusWarning: Color { isDark ? Color(hex: 0xE8A33D) : Color(hex: 0x8A5A00) }
    public var statusRecording: Color { isDark ? Color(hex: 0xFF453A) : Color(hex: 0xB42318) }
    public var destructiveText: Color { isDark ? Color(hex: 0xFF6961) : Color(hex: 0xB42318) }
    public var statusInfo: Color { isDark ? Color(hex: 0x7AA7FF) : Color(hex: 0x1D4ED8) }

    public var statusOkTintBackground: Color { isDark ? Color(hex: 0x1F3A27) : Color(hex: 0xE6F4EA) }
    public var statusOkTintForeground: Color { isDark ? Color(hex: 0x7EE29A) : Color(hex: 0x067647) }
    public var statusWarningTintBackground: Color { isDark ? Color(hex: 0x3A2E17) : Color(hex: 0xFEF3C7) }
    public var statusWarningTintForeground: Color { isDark ? Color(hex: 0xF2C46B) : Color(hex: 0x8A5A00) }
    public var statusErrorTintBackground: Color { isDark ? Color(hex: 0x3D1F1D) : Color(hex: 0xFDECEA) }
    public var statusErrorTintForeground: Color { isDark ? Color(hex: 0xFF8A80) : Color(hex: 0xB42318) }

    // MARK: Avatars

    /// Member fills, kept as dark hues in both modes (research §2.8);
    /// pair with `memberAvatarGlyph`.
    public var memberAvatars: [Color] {
        [0xE8A33D, 0x7AA7FF, 0x5EE0B4, 0xB79CFF, 0x8FD16A, 0xF0A050].map { Color(hex: $0) }
    }

    public var memberAvatarGlyph: Color { isDark ? .white : Color(hex: 0x1C1D20) }

    public func memberAvatar(at index: Int) -> Color {
        let palette = memberAvatars
        guard !palette.isEmpty else { return avatarOwner }
        return palette[((index % palette.count) + palette.count) % palette.count]
    }

    // MARK: Model icon tiles (research §2.6, both modes)

    public func tilePair(for color: ModelTileColor) -> (background: Color, foreground: Color) {
        switch color {
        case .gray:
            return isDark ? (Color(hex: 0x2A2C31), Color(hex: 0xC7C8CD))
                          : (Color(hex: 0xEDEEF0), Color(hex: 0x3A3C42))
        case .purple:
            return isDark ? (Color(hex: 0x2E2547), Color(hex: 0xB79CFF))
                          : (Color(hex: 0xEDE9F7), Color(hex: 0x5B3FBF))
        case .blue:
            return isDark ? (Color(hex: 0x1B2A44), Color(hex: 0x7AA7FF))
                          : (Color(hex: 0xE3ECFF), Color(hex: 0x1D4ED8))
        case .teal:
            return isDark ? (Color(hex: 0x173B36), Color(hex: 0x5EE0B4))
                          : (Color(hex: 0xDFF5EC), Color(hex: 0x0B6B4F))
        case .green:
            return isDark ? (Color(hex: 0x22361F), Color(hex: 0x8FD16A))
                          : (Color(hex: 0xE6F4DC), Color(hex: 0x2F6B1F))
        case .orange:
            return isDark ? (Color(hex: 0x3B2A17), Color(hex: 0xF0A050))
                          : (Color(hex: 0xFDEBD3), Color(hex: 0x9A4A00))
        }
    }
}

// MARK: - AppearanceMode -> ColorScheme?

extension AppearanceMode {
    /// `system` ("Match iPhone") resolves to `nil` so the system decides.
    public var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .dark: return .dark
        case .light: return .light
        }
    }
}

// MARK: - Environment access

extension EnvironmentValues {
    /// Current theme, resolved from the environment's `colorScheme`.
    /// Views that need a scheme-aware value should prefer
    /// `ThemeColors.resolved(for:)` with `@Environment(\.colorScheme)`;
    /// this entry exists for call sites that only have the environment.
    var themeColors: ThemeColors {
        get { self[ThemeColorsKey.self] }
        set { self[ThemeColorsKey.self] = newValue }
    }
}

private struct ThemeColorsKey: EnvironmentKey {
    static let defaultValue = ThemeColors(colorScheme: .dark)
}
