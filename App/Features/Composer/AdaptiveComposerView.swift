import SwiftUI
import Foundation
import UIKit
import PhotosUI
import UniformTypeIdentifiers
import LACModels
import LAFeatureState
import LAPersistence

/// The single adaptive composer surface. All capability-dependent visibility is
/// derived by `ComposerStateMachine`; unsupported controls are never rendered.
public struct AdaptiveComposerView: View {
    let coordinator: AppCoordinator
    let isAlwaysExpanded: Bool
    let onStartDictation: () -> Void
    let onStartLiveVoice: () -> Void
    let onOpenModelEditor: () -> Void
    let onOpenModalityModels: () -> Void

    @Namespace private var glassNS
    @FocusState private var composerFocused: Bool
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var showsModelMenu = false
    @State private var photoSelection: [PhotosPickerItem] = []
    @State private var showsFileImporter = false
    @State private var isImportingAttachments = false
    @State private var attachmentError: String?

    public init(
        coordinator: AppCoordinator,
        isAlwaysExpanded: Bool = false,
        onStartDictation: @escaping () -> Void = {},
        onStartLiveVoice: @escaping () -> Void = {},
        onOpenModelEditor: @escaping () -> Void = {},
        onOpenModalityModels: @escaping () -> Void = {}
    ) {
        self.coordinator = coordinator
        self.isAlwaysExpanded = isAlwaysExpanded
        self.onStartDictation = onStartDictation
        self.onStartLiveVoice = onStartLiveVoice
        self.onOpenModelEditor = onOpenModelEditor
        self.onOpenModalityModels = onOpenModalityModels
    }

    private var chat: ChatSessionStore { coordinator.chatSessionStore }
    private var capabilities: ServerCapabilitiesSnapshot { coordinator.capabilitiesSnapshot }
    private var theme: ThemeColors { ThemeColors.resolved(for: colorScheme) }
    private var composerAnimation: Animation? {
        reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.85)
    }
    private var actionAnimation: Animation? {
        reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.85)
    }

    // Keeping the card open while its menu or attachments are visible lets the
    // keyboard dismiss without removing controls the user still needs.
    private var isCardOpen: Bool {
        chat.isComposerFocused || isAlwaysExpanded || showsModelMenu || !chat.attachments.isEmpty
    }

    private var isImageModeActive: Bool {
        chat.isImageMode && !chat.isOffline && capabilities.hasImageGeneration
    }

    private var presentation: ComposerPresentation {
        ComposerStateMachine.derive(
            input: ComposerInputState(
                text: chat.composerText,
                attachments: chat.attachments,
                isFocused: isCardOpen,
                isAlwaysExpanded: isAlwaysExpanded,
                isImageMode: isImageModeActive
            ),
            capabilities: capabilities,
            isOffline: chat.isOffline,
            isReadOnly: chat.isReadOnly,
            isStreaming: chat.isStreaming
        )
    }

    private var availablePlusMenuItems: [ComposerPlusMenuItem] {
        guard presentation.canAddMoreAttachments else {
            return presentation.plusMenuItems.filter { $0 == .createImage }
        }
        return presentation.plusMenuItems
    }

    private var showPlusButton: Bool {
        presentation.showPlusButton && !availablePlusMenuItems.isEmpty
    }

    private var activeModel: ResolvedModel? {
        let modality: FeatureModality = isImageModeActive ? .imageGeneration : .chat
        let candidates = capabilities.models.filter { model in
            guard !model.isHidden else { return false }
            if isImageModeActive {
                return model.effectiveCapabilities.contains(.imageGeneration)
            }
            return model.isChatModel
        }
        guard !candidates.isEmpty else { return nil }

        if let selectedID = chat.selectedModelID,
           candidates.contains(where: { $0.id == selectedID }) {
            return candidates.first { $0.id == selectedID }
        }

        let defaultID = isImageModeActive
            ? capabilities.modalityDefaults.imageModelID
            : capabilities.modalityDefaults.chatModelID
        if let defaultID, candidates.contains(where: { $0.id == defaultID }) {
            return candidates.first { $0.id == defaultID }
        }

        if let effectiveID = capabilities.effectiveModelID(for: modality),
           candidates.contains(where: { $0.id == effectiveID }) {
            return candidates.first { $0.id == effectiveID }
        }
        return candidates.first
    }

    private var textBinding: Binding<String> {
        Binding(
            get: { chat.composerText },
            set: { chat.composerText = $0 }
        )
    }

    public var body: some View {
        GlassEffectContainer(spacing: 8) {
            if presentation.isComposerHiddenForReadOnly {
                readOnlyPill
            } else {
                VStack(spacing: 8) {
                    if isImageModeActive {
                        ImageModeChipView(onExit: leaveImageMode)
                    }

                    composerRow
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("adaptive-composer")
        .animation(composerAnimation, value: isCardOpen)
        .fileImporter(
            isPresented: $showsFileImporter,
            allowedContentTypes: [.item],
            allowsMultipleSelection: true
        ) { result in
            if case let .success(urls) = result {
                importFiles(urls)
            } else if case let .failure(error) = result {
                attachmentError = error.localizedDescription
            }
        }
        .onAppear {
            if chat.isImageMode && !isImageModeActive {
                leaveImageMode()
            }
            if composerFocused != chat.isComposerFocused {
                composerFocused = chat.isComposerFocused
            }
        }
        .onChange(of: composerFocused) { _, focused in
            if chat.isComposerFocused != focused {
                chat.isComposerFocused = focused
            }
        }
        .onChange(of: chat.isComposerFocused) { _, focused in
            if composerFocused != focused {
                composerFocused = focused
            }
        }
        .onChange(of: photoSelection) { _, items in
            importPhotos(items)
        }
        .onChange(of: isImageModeActive) { _, active in
            if active, let model = activeModel {
                chat.selectedModelID = model.id
            } else if !active && chat.isImageMode {
                leaveImageMode()
            }
        }
        .alert(
            "Attachment error",
            isPresented: Binding(
                get: { attachmentError != nil },
                set: { if !$0 { attachmentError = nil } }
            )
        ) {
            Button("OK") { attachmentError = nil }
        } message: {
            Text(attachmentError ?? "")
        }
    }

    private var readOnlyPill: some View {
        Text("You can read chats in this library")
            .font(Typography.secondary)
            .foregroundStyle(theme.textSecondary)
            .padding(.horizontal, 18)
            .frame(minHeight: GlassTokens.idleComposerHeight)
            .glassEffect(.regular, in: Capsule())
            .glassEffectID("composer", in: glassNS)
    }

    // Keep ONE persistent TextField and ONE persistent glass container across
    // idle and focused states so SwiftUI never tears down the focused input
    // while morphing between the idle pill and the expanded composer card.
    private var composerRow: some View {
        HStack(alignment: .bottom, spacing: 8) {
            if !isCardOpen && showPlusButton {
                plusButton(size: GlassTokens.idleComposerHeight)
            }

            VStack(spacing: isCardOpen ? 10 : 0) {
                if isCardOpen && !chat.attachments.isEmpty {
                    AttachmentStripView(attachments: chat.attachments) { attachment in
                        chat.attachments.removeAll { $0.id == attachment.id }
                    }
                }

                HStack(spacing: 4) {
                    TextField(presentation.fieldPlaceholder, text: textBinding, axis: .vertical)
                        .lineLimit(isCardOpen ? 1...5 : 1...1)
                        .font(Typography.body)
                        .foregroundStyle(theme.textPrimary)
                        .padding(.horizontal, isCardOpen ? 8 : 0)
                        .focused($composerFocused)
                        .accessibilityIdentifier("composer-input")

                    if !isCardOpen && presentation.showInlineMic {
                        micButton(size: 40)
                    }
                }

                if isCardOpen {
                    HStack(spacing: 8) {
                        if showPlusButton {
                            plusButton(size: GlassTokens.chipHeight)
                        }

                        if presentation.showModelChip, let model = activeModel {
                            modelChip(for: model)
                        }

                        Spacer(minLength: 0)

                        if presentation.showMicButton {
                            micButton(size: GlassTokens.chipHeight)
                        }

                        if presentation.primaryAction != .none {
                            primaryButton(size: 40)
                        }
                    }
                }
            }
            .padding(.leading, isCardOpen ? 10 : 18)
            .padding(.trailing, isCardOpen ? 10 : 6)
            .padding(.vertical, isCardOpen ? 12 : 0)
            .frame(maxWidth: .infinity, minHeight: GlassTokens.idleComposerHeight)
            .glassEffect(
                .regular.interactive(),
                in: RoundedRectangle(
                    cornerRadius: GlassTokens.composerCornerRadius,
                    style: .continuous
                )
            )
            .glassEffectID("composer", in: glassNS)

            if !isCardOpen && presentation.primaryAction != .none {
                primaryButton(size: GlassTokens.idleComposerHeight)
            }
        }
    }

    @ViewBuilder
    private func modelChip(for model: ResolvedModel) -> some View {
        let chip = ModelChipView(
            model: model,
            isInteractive: presentation.isModelChipInteractive
        ) {
            composerFocused = false
            chat.isComposerFocused = false
            showsModelMenu = true
        }

        if !presentation.isModelChipInteractive {
            chip
        } else if horizontalSizeClass == .regular {
            chip.popover(isPresented: $showsModelMenu) {
                modelMenu
            }
        } else {
            chip.sheet(isPresented: $showsModelMenu) {
                modelMenu
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
    }

    private var modelMenu: some View {
        ModelMenuPopover(
            coordinator: coordinator,
            isImageMode: isImageModeActive,
            onDismiss: { showsModelMenu = false },
            onOpenModelEditor: onOpenModelEditor,
            onOpenModalityModels: onOpenModalityModels
        )
    }

    private func plusButton(size: CGFloat) -> some View {
        Menu {
            ForEach(availablePlusMenuItems, id: \.self) { item in
                switch item {
                case .createImage:
                    Button(action: enterImageMode) {
                        Label("Create image", systemImage: "photo")
                    }
                case .photo:
                    PhotosPicker(selection: $photoSelection, matching: .images) {
                        Label("Photo", systemImage: "photo")
                    }
                case .file:
                    Button(action: { showsFileImporter = true }) {
                        Label("File", systemImage: "doc")
                    }
                }
            }
        } label: {
            Image(systemName: "plus")
                .font(.system(size: size == 52 ? 22 : 20, weight: .medium))
                .frame(width: size, height: size)
                .background(isCardOpen ? theme.raisedFillAlpha : Color.clear, in: .circle)
                .quietGlassSurface(in: .circle, interactive: true)
        }
        .buttonStyle(.plain)
        .frame(
            width: max(size, GlassTokens.minimumTouchTarget),
            height: max(size, GlassTokens.minimumTouchTarget)
        )
        .accessibilityLabel("Attach or create")
    }

    private func micButton(size: CGFloat) -> some View {
        Button(action: onStartDictation) {
            Image(systemName: "mic")
                .font(.system(size: 20, weight: .medium))
                .frame(width: size, height: size)
                .foregroundStyle(theme.textSecondary)
        }
        .buttonStyle(.plain)
        .frame(
            width: max(size, GlassTokens.minimumTouchTarget),
            height: max(size, GlassTokens.minimumTouchTarget)
        )
        .accessibilityLabel("Dictate")
    }

    private func primaryButton(size: CGFloat) -> some View {
        Button(action: performPrimaryAction) {
            Image(systemName: primarySymbol)
                .font(.system(size: size == 52 ? 22 : 20, weight: .semibold))
                .frame(width: size, height: size)
                .foregroundStyle(theme.primaryActionGlyph)
                .background(theme.primaryActionFill, in: .circle)
                .glassEffect(.regular.interactive(), in: .circle)
                .glassEffectID("composer-action", in: glassNS)
        }
        .buttonStyle(.plain)
        .animation(actionAnimation, value: presentation.primaryAction)
        .frame(
            width: max(size, GlassTokens.minimumTouchTarget),
            height: max(size, GlassTokens.minimumTouchTarget)
        )
        .accessibilityLabel(primaryLabel)
    }

    private var primarySymbol: String {
        switch presentation.primaryAction {
        case .none: return "arrow.up"
        case .liveVoice: return "waveform"
        case .stop: return "stop.fill"
        case .send: return "arrow.up"
        }
    }

    private var primaryLabel: String {
        switch presentation.primaryAction {
        case .none: return ""
        case .liveVoice: return "Start live voice"
        case .stop: return "Stop generating"
        case .send: return isImageModeActive ? "Create image" : "Send"
        }
    }

    private func performPrimaryAction() {
        switch presentation.primaryAction {
        case .none:
            return
        case .liveVoice:
            onStartLiveVoice()
        case .stop:
            Task { @MainActor in await chat.stopStreaming() }
        case .send:
            if chat.isImageMode && !isImageModeActive {
                leaveImageMode()
            }
            Task { @MainActor in await chat.sendMessage() }
        }
    }

    private func enterImageMode() {
        guard presentation.canCreateImage,
              let imageID = capabilities.effectiveModelID(for: .imageGeneration)
                ?? capabilities.models.first(where: {
                    !$0.isHidden && $0.effectiveCapabilities.contains(.imageGeneration)
                })?.id else { return }

        chat.isImageMode = true
        chat.attachments = []
        chat.selectedModelID = imageID
        composerFocused = true
        chat.isComposerFocused = true
    }

    private func leaveImageMode() {
        chat.isImageMode = false
        showsModelMenu = false
        if let chatID = capabilities.effectiveModelID(for: .chat)
            ?? capabilities.models.first(where: { !$0.isHidden && $0.isChatModel })?.id {
            chat.selectedModelID = chatID
        }
    }

    private func importPhotos(_ items: [PhotosPickerItem]) {
        guard !items.isEmpty else { return }
        guard !isImportingAttachments else {
            photoSelection = []
            return
        }
        if chat.isImageMode { leaveImageMode() }
        isImportingAttachments = true

        Task { @MainActor in
            defer {
                isImportingAttachments = false
                photoSelection = []
            }
            do {
                let store = try await AssetStore()
                let remaining = max(0, ComposerStateMachine.maxAttachments - chat.attachments.count)
                guard remaining > 0 else { return }

                for item in items.prefix(remaining) {
                    guard let data = try await item.loadTransferable(type: Data.self),
                          let image = UIImage(data: data),
                          let jpeg = compressedJPEG(from: image) else { continue }
                    let assetID = "\(UUID().uuidString).jpg"
                    try await store.saveAsset(jpeg, assetID: assetID)
                    chat.attachments.append(MessageAttachment(
                        kind: .image,
                        filename: "Photo.jpg",
                        mimeType: "image/jpeg",
                        localAssetID: assetID,
                        byteCount: jpeg.count
                    ))
                    chat.isComposerFocused = true
                }
            } catch {
                attachmentError = error.localizedDescription
            }
        }
    }

    private func importFiles(_ urls: [URL]) {
        guard !urls.isEmpty, !isImportingAttachments else { return }
        if chat.isImageMode { leaveImageMode() }
        isImportingAttachments = true

        Task { @MainActor in
            defer { isImportingAttachments = false }
            do {
                let store = try await AssetStore()
                let remaining = max(0, ComposerStateMachine.maxAttachments - chat.attachments.count)
                guard remaining > 0 else { return }

                for url in urls.prefix(remaining) {
                    let attachment = try await makeFileAttachment(from: url, store: store)
                    chat.attachments.append(attachment)
                    chat.isComposerFocused = true
                }
            } catch {
                attachmentError = error.localizedDescription
            }
        }
    }

    private func makeFileAttachment(from url: URL, store: AssetStore) async throws -> MessageAttachment {
        guard url.startAccessingSecurityScopedResource() else {
            throw NSError(
                domain: "LocalAIChat.Attachment",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Could not access the selected file."]
            )
        }
        defer { url.stopAccessingSecurityScopedResource() }

        let data = try Data(contentsOf: url)
        let contentType = try url.resourceValues(forKeys: [.contentTypeKey]).contentType
        let kind: AttachmentKind
        if contentType?.conforms(to: .pdf) == true {
            kind = .pdf
        } else if contentType?.conforms(to: .plainText) == true {
            kind = .textFile
        } else {
            kind = .other
        }

        let identifier = UUID().uuidString
        let extensionName = contentType?.preferredFilenameExtension ?? url.pathExtension
        let assetID = extensionName.isEmpty ? identifier : "\(identifier).\(extensionName)"
        try await store.saveAsset(data, assetID: assetID)

        return MessageAttachment(
            kind: kind,
            filename: url.lastPathComponent,
            mimeType: contentType?.preferredMIMEType ?? "application/octet-stream",
            localAssetID: assetID,
            byteCount: data.count
        )
    }

    private func compressedJPEG(from image: UIImage) -> Data? {
        guard image.size.width > 0, image.size.height > 0 else { return nil }
        let maximumSide: CGFloat = 2048
        let scale = min(1, maximumSide / max(image.size.width, image.size.height))
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let renderer = UIGraphicsImageRenderer(size: size)
        let resized = renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        return resized.jpegData(compressionQuality: 0.82)
    }
}
