import Foundation
import LACModels

/// The solid primary action the adaptive composer can render.
///
/// Exactly one of these appears in the composer row; `.none` means the button
/// is hidden (never a disabled dead control).
public enum ComposerPrimaryAction: Sendable, Equatable {
    case none
    case send
    case liveVoice
    case stop
}

/// Entries of the composer `+` menu. Only supported entries are ever exposed;
/// unsupported features are hidden, never disabled.
public enum ComposerPlusMenuItem: Sendable, Equatable, Hashable {
    case createImage
    case photo
    case file
}

/// User-driven composer state. Pure data: the state machine derives the full
/// presentation from this snapshot plus server capabilities and session flags.
public struct ComposerInputState: Sendable, Equatable {
    /// Current field content (chat text or image-mode prompt).
    public var text: String
    /// Attachments staged in the focused-card tray (max 4).
    public var attachments: [MessageAttachment]
    /// The field currently has keyboard focus (opens the focused card).
    public var isFocused: Bool
    /// iPad / wide layouts keep the composer expanded as an open card.
    public var isAlwaysExpanded: Bool
    /// "Create image" generation mode owns the model chip and primary action.
    public var isImageMode: Bool

    public init(
        text: String = "",
        attachments: [MessageAttachment] = [],
        isFocused: Bool = false,
        isAlwaysExpanded: Bool = false,
        isImageMode: Bool = false
    ) {
        self.text = text
        self.attachments = attachments
        self.isFocused = isFocused
        self.isAlwaysExpanded = isAlwaysExpanded
        self.isImageMode = isImageMode
    }

    /// Sendable content: non-blank text or at least one attachment.
    public var hasTextOrAttachments: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !attachments.isEmpty
    }

    /// The focused card is open while the field is focused or the layout is
    /// always expanded (iPad).
    public var isCardOpen: Bool {
        isFocused || isAlwaysExpanded
    }
}

/// The complete, deterministic render description for the adaptive composer.
public struct ComposerPresentation: Sendable, Equatable {
    /// The `+` circle is shown (vision or image generation available online).
    public var showPlusButton: Bool
    /// Capability facts tracked individually for the `+` menu.
    public var canCreateImage: Bool
    public var canAttachPhoto: Bool
    public var canAttachFile: Bool
    /// The `+` menu entries that may actually be shown right now.
    public var plusMenuItems: [ComposerPlusMenuItem]
    /// Mic nested inside the field (idle row, card closed).
    public var showInlineMic: Bool
    /// Mic in the focused bottom row next to the primary button.
    public var showMicButton: Bool
    /// The single solid primary button.
    public var primaryAction: ComposerPrimaryAction
    /// The 36 pt model chip is shown (focused card or always-expanded layout).
    public var showModelChip: Bool
    /// The chip opens a model menu only when there is more than one model to pick.
    public var isModelChipInteractive: Bool
    /// Fewer than 4 attachments staged, so another can be added.
    public var canAddMoreAttachments: Bool
    /// Read-only shared chats hide the composer entirely (calm footer instead).
    public var isComposerHiddenForReadOnly: Bool
    /// Field placeholder copy for the current state.
    public var fieldPlaceholder: String

    public init(
        showPlusButton: Bool,
        canCreateImage: Bool,
        canAttachPhoto: Bool,
        canAttachFile: Bool,
        plusMenuItems: [ComposerPlusMenuItem],
        showInlineMic: Bool,
        showMicButton: Bool,
        primaryAction: ComposerPrimaryAction,
        showModelChip: Bool,
        isModelChipInteractive: Bool,
        canAddMoreAttachments: Bool,
        isComposerHiddenForReadOnly: Bool,
        fieldPlaceholder: String
    ) {
        self.showPlusButton = showPlusButton
        self.canCreateImage = canCreateImage
        self.canAttachPhoto = canAttachPhoto
        self.canAttachFile = canAttachFile
        self.plusMenuItems = plusMenuItems
        self.showInlineMic = showInlineMic
        self.showMicButton = showMicButton
        self.primaryAction = primaryAction
        self.showModelChip = showModelChip
        self.isModelChipInteractive = isModelChipInteractive
        self.canAddMoreAttachments = canAddMoreAttachments
        self.isComposerHiddenForReadOnly = isComposerHiddenForReadOnly
        self.fieldPlaceholder = fieldPlaceholder
    }

    /// Number of top-level elements the idle row renders: optional `+`, the
    /// field (always present; the inline mic nests inside it and does not
    /// count), and the optional solid primary. Strict rule: never more than 3.
    public var idleRowElementCount: Int {
        (showPlusButton ? 1 : 0) + 1 + (primaryAction == .none ? 0 : 1)
    }
}

/// Pure, deterministic progressive-disclosure rules for the Adaptive Composer.
///
/// Every derived value comes only from the inputs and the capabilities
/// snapshot; there is no stored state and no clock. See
/// `docs/research/03-design-spec-chat-composer.md` §4 and
/// `design/handoff/README.md` ("The composer").
public enum ComposerStateMachine {
    /// Hard cap on staged attachments in the focused-card tray.
    public static let maxAttachments = 4

    /// The single derivation entry point.
    public static func derive(
        input: ComposerInputState,
        capabilities: ServerCapabilitiesSnapshot,
        isOffline: Bool,
        isReadOnly: Bool,
        isStreaming: Bool
    ) -> ComposerPresentation {
        // Capability facts (positive `.available` health evidence required).
        let canCreateImage = capabilities.hasImageGeneration
        let canAttachPhoto = capabilities.hasVision
        let canAttachFile = capabilities.hasVision
        let canAttach = canCreateImage || canAttachPhoto || canAttachFile

        // `+` button: only when attachments/image generation are supported and
        // the server is reachable and writable.
        let showPlusButton = canAttach && !isOffline && !isReadOnly

        // `+` menu filtering: Create image / Photo need the live server; file
        // attachments may still be queued offline (but the button itself is
        // hidden offline per the strict rule above).
        var plusMenuItems: [ComposerPlusMenuItem] = []
        if canCreateImage && !isOffline && !isReadOnly {
            plusMenuItems.append(.createImage)
        }
        if canAttachPhoto && !isOffline && !isReadOnly {
            plusMenuItems.append(.photo)
        }
        if canAttachFile && !isReadOnly {
            plusMenuItems.append(.file)
        }

        // Dictation mic: hidden offline, read-only, in image mode, and while a
        // response streams.
        let micAvailable = capabilities.hasDictation
            && !isOffline && !isReadOnly && !input.isImageMode && !isStreaming

        // Primary action precedence: Stop wins over everything; read-only hides
        // it; sendable content sends (even offline, it queues); Live Voice is
        // the fallback only while online, not in image mode.
        let primaryAction: ComposerPrimaryAction
        if isStreaming {
            primaryAction = .stop
        } else if isReadOnly {
            primaryAction = .none
        } else if input.hasTextOrAttachments {
            primaryAction = .send
        } else if capabilities.hasRealtime && !isOffline && !input.isImageMode {
            primaryAction = .liveVoice
        } else {
            primaryAction = .none
        }

        // Model chip: shown in the focused card (or always-expanded iPad
        // layout); interactive only when there is a real choice to make.
        let showModelChip = input.isCardOpen
        let imageModelCount = capabilities.models.filter { model in
            !model.isHidden && model.effectiveCapabilities.contains(.imageGeneration)
        }.count
        let isModelChipInteractive = input.isImageMode
            ? imageModelCount > 1
            : capabilities.chatModelCount > 1

        let fieldPlaceholder = isOffline
            ? "Write now, it’ll send later"
            : "Ask anything"

        return ComposerPresentation(
            showPlusButton: showPlusButton,
            canCreateImage: canCreateImage,
            canAttachPhoto: canAttachPhoto,
            canAttachFile: canAttachFile,
            plusMenuItems: plusMenuItems,
            showInlineMic: micAvailable && !input.isCardOpen,
            showMicButton: micAvailable,
            primaryAction: primaryAction,
            showModelChip: showModelChip,
            isModelChipInteractive: isModelChipInteractive,
            canAddMoreAttachments: input.attachments.count < maxAttachments,
            isComposerHiddenForReadOnly: isReadOnly,
            fieldPlaceholder: fieldPlaceholder
        )
    }
}
