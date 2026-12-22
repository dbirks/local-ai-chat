import SwiftUI
import LACModels
import LAFeatureState

/// Custom glass model picker used as an iPad popover or an iPhone sheet.
public struct ModelMenuPopover: View {
    let coordinator: AppCoordinator
    let isImageMode: Bool
    let onDismiss: () -> Void
    let onOpenModelEditor: () -> Void
    let onOpenModalityModels: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dismiss) private var dismiss

    public init(
        coordinator: AppCoordinator,
        isImageMode: Bool,
        onDismiss: @escaping () -> Void,
        onOpenModelEditor: @escaping () -> Void = {},
        onOpenModalityModels: @escaping () -> Void = {}
    ) {
        self.coordinator = coordinator
        self.isImageMode = isImageMode
        self.onDismiss = onDismiss
        self.onOpenModelEditor = onOpenModelEditor
        self.onOpenModalityModels = onOpenModalityModels
    }

    private var theme: ThemeColors { ThemeColors.resolved(for: colorScheme) }
    private var store: ModelsSettingsStore { coordinator.modelsSettingsStore }
    private var serverName: String { coordinator.serverProfile?.name ?? "server" }

    private var models: [ResolvedModel] {
        store.resolvedModels.filter { model in
            guard !model.isHidden else { return false }
            return isImageMode
                ? model.effectiveCapabilities.contains(.imageGeneration)
                : model.isChatModel
        }
    }

    private var activeModelID: String? {
        let candidates = models
        if let selectedID = coordinator.chatSessionStore.selectedModelID,
           candidates.contains(where: { $0.id == selectedID }) {
            return selectedID
        }
        let defaultID = isImageMode
            ? store.modalityDefaults.imageModelID
            : store.modalityDefaults.chatModelID
        if let defaultID, candidates.contains(where: { $0.id == defaultID }) {
            return defaultID
        }
        let modality: FeatureModality = isImageMode ? .imageGeneration : .chat
        if let effectiveID = coordinator.capabilitiesSnapshot.effectiveModelID(for: modality),
           candidates.contains(where: { $0.id == effectiveID }) {
            return effectiveID
        }
        return candidates.first?.id
    }

    private var header: String {
        "\(isImageMode ? "Image" : "Chat") models on \(serverName)"
    }

    private var menuWidth: CGFloat {
        horizontalSizeClass == .regular ? 360 : .infinity
    }

    public var body: some View {
        VStack(spacing: 0) {
            Text(header)
                .font(Typography.caption)
                .foregroundStyle(theme.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 4)

            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(models) { model in
                        Button(action: { selectModel(model) }) {
                            modelRow(for: model)
                        }
                        .buttonStyle(.plain)
                        .contentShape(Rectangle())
                        .accessibilityLabel("Select \(model.displayName)")
                        .accessibilityValue(model.id == activeModelID ? "Current" : "")
                    }
                }
            }
            .frame(maxHeight: 360)

            Rectangle()
                .fill(theme.separator)
                .frame(height: 1)
                .padding(.vertical, 4)

            footerButton(
                "Edit names and icons",
                systemImage: "pencil",
                action: {
                    dismiss()
                    onDismiss()
                    onOpenModelEditor()
                }
            )
            footerButton(
                "Voice, dictation and images",
                systemImage: "slider.horizontal.3",
                action: {
                    dismiss()
                    onDismiss()
                    onOpenModalityModels()
                }
            )
        }
        .padding(.vertical, 6)
        .frame(maxWidth: menuWidth)
        .quietGlassSurface(
            in: RoundedRectangle(cornerRadius: 24, style: .continuous),
            interactive: true
        )
    }

    private func modelRow(for model: ResolvedModel) -> some View {
        HStack(spacing: 12) {
            ModelIconTile(
                icon: model.icon,
                color: model.color,
                size: GlassTokens.tileSizeRow
            )

            VStack(alignment: .leading, spacing: 1) {
                if model.customization == nil || model.displayName == model.id {
                    Text(model.id)
                        .font(Typography.rowTitle)
                        .monospaced()
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Text("Not renamed yet")
                        .font(Typography.caption)
                        .foregroundStyle(theme.textSecondary)
                } else {
                    Text(model.displayName)
                        .font(Typography.rowTitle)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Text(model.id)
                        .font(Typography.modelID)
                        .foregroundStyle(theme.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(theme.textPrimary)

            Spacer(minLength: 8)

            if model.id == activeModelID {
                Image(systemName: "checkmark")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(theme.textPrimary)
                    .accessibilityLabel("Current")
            }
        }
        .frame(minHeight: 54)
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
    }

    private func footerButton(
        _ title: String,
        systemImage: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(Typography.rowTitle)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.plain)
        .foregroundStyle(theme.textPrimary)
        .frame(minHeight: 46)
        .padding(.horizontal, 16)
        .contentShape(Rectangle())
    }

    private func selectModel(_ model: ResolvedModel) {
        Task { @MainActor in
            let modality: FeatureModality = isImageMode ? .imageGeneration : .chat
            coordinator.chatSessionStore.selectedModelID = model.id
            await store.setModalityDefault(modality: modality, modelID: model.id)

            if !isImageMode, var conversation = coordinator.chatSessionStore.activeConversation {
                conversation.defaultModelID = model.id
                coordinator.chatSessionStore.activeConversation = conversation
            }

            coordinator.refreshCapabilities()
            coordinator.chatSessionStore.capabilities = coordinator.capabilitiesSnapshot
            onDismiss()
            dismiss()
        }
    }
}
