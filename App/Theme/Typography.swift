import SwiftUI

/// Quiet Glass type scale mapped to native Dynamic Type styles.
///
/// Board sizes (design/handoff) map to semantic styles — never hard-code
/// point sizes, so Dynamic Type and accessibility text sizes keep working.
/// Monospaced styles use SF Mono for model IDs and code.
public enum Typography {
    public static var largeTitle: Font { .largeTitle.weight(.bold) }
    public static var title: Font { .title.weight(.semibold) }
    /// Empty-state greeting (30 pt semibold on the board).
    public static var greeting: Font { .title.weight(.semibold) }
    public static var title2: Font { .title2.weight(.semibold) }
    /// Sheet titles (22 pt on the board).
    public static var sheetTitle: Font { .title2.weight(.semibold) }
    public static var callout: Font { .callout }
    /// List rows (16 pt on the board).
    public static var rowTitle: Font { .callout }
    public static var subheadline: Font { .subheadline }
    /// Secondary text (15 pt on the board).
    public static var secondary: Font { .subheadline }
    public static var footnote: Font { .footnote }
    /// Captions (13 pt on the board).
    public static var caption: Font { .footnote }
    public static var body: Font { .body }
    /// Message body (17/25 on the board).
    public static var messageBody: Font { .body }

    // Monospaced (SF Mono) — model IDs and code, 11–13 pt on the board.

    public static var monoCaption: Font { .system(.caption, design: .monospaced) }
    public static var monoCaption2: Font { .system(.caption2, design: .monospaced) }
    public static var monoFootnote: Font { .system(.footnote, design: .monospaced) }
    public static var monoBody: Font { .system(.body, design: .monospaced) }
    /// Raw model IDs in menus and the editor.
    public static var modelID: Font { .system(.caption, design: .monospaced) }
}

/// Semantic font roles for `View.quietGlassFont(_:)`.
public enum QuietGlassFont: Sendable {
    case largeTitle, title, greeting, title2, sheetTitle
    case callout, rowTitle, subheadline, secondary, footnote, caption
    case body, messageBody
    case monoCaption, monoCaption2, monoFootnote, monoBody, modelID

    public var font: Font {
        switch self {
        case .largeTitle: return Typography.largeTitle
        case .title: return Typography.title
        case .greeting: return Typography.greeting
        case .title2: return Typography.title2
        case .sheetTitle: return Typography.sheetTitle
        case .callout: return Typography.callout
        case .rowTitle: return Typography.rowTitle
        case .subheadline: return Typography.subheadline
        case .secondary: return Typography.secondary
        case .footnote: return Typography.footnote
        case .caption: return Typography.caption
        case .body: return Typography.body
        case .messageBody: return Typography.messageBody
        case .monoCaption: return Typography.monoCaption
        case .monoCaption2: return Typography.monoCaption2
        case .monoFootnote: return Typography.monoFootnote
        case .monoBody: return Typography.monoBody
        case .modelID: return Typography.modelID
        }
    }
}

extension View {
    /// Applies a Quiet Glass Dynamic Type font role.
    public func quietGlassFont(_ role: QuietGlassFont) -> some View {
        font(role.font)
    }
}
