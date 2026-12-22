import SwiftUI
import LACModels
import LAFeatureState

/// Grouped defaults for chat and each discovered optional modality.
public struct ModalityModelsSheet: View {
    let coordinator: AppCoordinator

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss

    public init(coordinator: AppCoordinator) {
        self.coordinator = coordinator
    }

    private var store: ModelsSettingsStore { coordinator.modelsSettingsStore }
    private var capabilities: ServerCapabilitiesSnapshot { coordinator.capabilitiesSnapshot }
    private var theme: ThemeColors { ThemeColors.resolved(for: colorScheme) }
    private var serverName: String { coordinator.serverProfile?.name ?? "server" }

    private func candidates(for modality: FeatureModality) -> [ResolvedModel] {
        store.resolvedModels.filter { model in
            guard !model.isHidden else { return false }
            switch modality {
            case .chat, .vision:
                return model.isChatModel
            case .dictation:
                return model.effectiveCapabilities.contains(.dictation)
            case .speech:
                return model.effectiveCapabilities.contains(.speech)
            case .imageGeneration:
                return model.effectiveCapabilities.contains(.imageGeneration)
            case .realtime:
                return model.effectiveCapabilities.contains(.realtime)
            }
        }
    }

    private var chatModels: [ResolvedModel] { candidates(for: .chat) }
    private var dictationModels: [ResolvedModel] { candidates(for: .dictation) }
    private var speechModels: [ResolvedModel] { candidates(for: .speech) }
    private var realtimeModels: [ResolvedModel] { candidates(for: .realtime) }
    private var imageModels: [ResolvedModel] { candidates(for: .imageGeneration) }
    private var hasVoiceOrImages: Bool {
        !dictationModels.isEmpty
            || !speechModels.isEmpty
            || !realtimeModels.isEmpty
            || !imageModels.isEmpty
    }

    public var body: some View {
        NavigationStack {
            Form {
                if !chatModels.isEmpty {
                    Section("Chat") {
                        Picker("Default model", selection: modelBinding(for: .chat)) {
                            ForEach(chatModels) { model in
                                Text(model.displayName).tag(model.id)
                            }
                        }
                        .pickerStyle(.menu)
                    }
                }

                if hasVoiceOrImages {
                    Section("Voice and images") {
                        if !dictationModels.isEmpty {
                            modalityRow(
                                for: .dictation,
                                title: "Dictation",
                                systemImage: "mic"
                            )
                        }
                        if !speechModels.isEmpty {
                            modalityRow(
                                for: .speech,
                                title: "Read aloud",
                                systemImage: "speaker.wave.1",
                                includesVoiceID: true
                            )
                        }
                        if !realtimeModels.isEmpty {
                            modalityRow(
                                for: .realtime,
                                title: "Live voice",
                                systemImage: "waveform",
                                includesVoiceID: true
                            )
                        }
                        if !imageModels.isEmpty {
                            modalityRow(
                                for: .imageGeneration,
                                title: "Image generation",
                                systemImage: "photo"
                            )
                        }
                    }
                }

                Section {
                    Text(
                        "Only what \(serverName) offers is listed. Anything missing here never shows up in the chat."
                    )
                    .font(Typography.caption)
                    .foregroundStyle(theme.textSecondary)
                }
            }
            .navigationTitle(serverName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close", action: { dismiss() })
                }
            }
            .scrollContentBackground(.hidden)
            .background(theme.sheetBackground)
        }
        .onDisappear {
            Task { @MainActor in await persistVoiceDefaults() }
        }
    }

    private func modalityRow(
        for modality: FeatureModality,
        title: String,
        systemImage: String,
        includesVoiceID: Bool = false
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker(
                selection: modelBinding(for: modality),
                label: Label(title, systemImage: systemImage)
            ) {
                ForEach(candidates(for: modality)) { model in
                    Text(model.displayName).tag(model.id)
                }
            }
            .pickerStyle(.menu)

            if includesVoiceID {
                TextField("Voice ID", text: voiceBinding(for: modality))
                    .font(Typography.footnote)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onSubmit {
                        Task { @MainActor in await persistVoice(for: modality) }
                    }
            }
        }
        .padding(.vertical, 4)
    }

    private func currentModelID(for modality: FeatureModality) -> String {
        let models = candidates(for: modality)
        let defaults = store.modalityDefaults
        let preferredID: String?
        switch modality {
        case .chat, .vision:
            preferredID = defaults.chatModelID
        case .dictation:
            preferredID = defaults.dictationModelID
        case .speech:
            preferredID = defaults.speechModelID
        case .imageGeneration:
            preferredID = defaults.imageModelID
        case .realtime:
            preferredID = defaults.realtimeModelID
        }

        if let preferredID, models.contains(where: { $0.id == preferredID }) {
            return preferredID
        }
        if let effectiveID = capabilities.effectiveModelID(for: modality),
           models.contains(where: { $0.id == effectiveID }) {
            return effectiveID
        }
        return models.first?.id ?? ""
    }

    private func modelBinding(for modality: FeatureModality) -> Binding<String> {
        Binding(
            get: { currentModelID(for: modality) },
            set: { modelID in
                guard !modelID.isEmpty else { return }
                Task { @MainActor in await selectModel(modelID, for: modality) }
            }
        )
    }

    private func voiceBinding(for modality: FeatureModality) -> Binding<String> {
        Binding(
            get: {
                switch modality {
                case .speech: return store.modalityDefaults.speechVoiceID
                case .realtime: return store.modalityDefaults.realtimeVoiceID
                default: return ""
                }
            },
            set: { voiceID in
                var defaults = store.modalityDefaults
                switch modality {
                case .speech:
                    defaults.speechVoiceID = voiceID
                case .realtime:
                    defaults.realtimeVoiceID = voiceID
                default:
                    break
                }
                store.modalityDefaults = defaults
            }
        )
    }

    private func selectModel(_ modelID: String, for modality: FeatureModality) async {
        await store.setModalityDefault(modality: modality, modelID: modelID)

        let imageModeActive = coordinator.chatSessionStore.isImageMode
            && !coordinator.chatSessionStore.isOffline
            && capabilities.hasImageGeneration
        if (modality == .chat && !imageModeActive)
            || (modality == .imageGeneration && imageModeActive) {
            coordinator.chatSessionStore.selectedModelID = modelID
        }
        if modality == .chat, var conversation = coordinator.chatSessionStore.activeConversation {
            conversation.defaultModelID = modelID
            coordinator.chatSessionStore.activeConversation = conversation
        }

        coordinator.refreshCapabilities()
        coordinator.chatSessionStore.capabilities = coordinator.capabilitiesSnapshot
    }

    private func persistVoice(for modality: FeatureModality) async {
        let modelID: String?
        switch modality {
        case .speech:
            modelID = store.modalityDefaults.speechModelID
        case .realtime:
            modelID = store.modalityDefaults.realtimeModelID
        default:
            return
        }
        // Saving the modality default also persists the complete preferences
        // value, including the voice ID edited immediately above it.
        await store.setModalityDefault(modality: modality, modelID: modelID)
        coordinator.refreshCapabilities()
        coordinator.chatSessionStore.capabilities = coordinator.capabilitiesSnapshot
    }

    private func persistVoiceDefaults() async {
        if !speechModels.isEmpty { await persistVoice(for: .speech) }
        if !realtimeModels.isEmpty { await persistVoice(for: .realtime) }
    }
}
