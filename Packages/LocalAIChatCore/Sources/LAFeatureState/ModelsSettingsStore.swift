import Foundation
import LACModels
#if canImport(Observation)
import Observation
#endif

/// Model discovery, customization, and per-modality default state.
#if canImport(Observation)
@Observable
#endif
@MainActor
public final class ModelsSettingsStore {
    public var resolvedModels: [ResolvedModel] = []
    public var customizations: [ModelCustomization] = []
    public var preferences: UserPreferences = UserPreferences()
    public var health: [FeatureModality: ModalityHealth] = [:]
    public var isRefreshing = false
    public var lastLatencyMs: Int?
    public var errorMessage: String?
    public var baseURLString = ""
    public var apiKey: String?
    public var customHeaders: [HTTPHeaderPair] = []
    public var trustSelfSignedCert = false
    public private(set) var serverProfile: ServerProfile?

    private let persistence: any PersistenceServicing
    private let discovery: any DiscoveryServicing
    private var serverSecrets: ServerSecrets?

    public init(
        persistence: any PersistenceServicing,
        discovery: any DiscoveryServicing,
        serverProfile: ServerProfile? = nil,
        serverSecrets: ServerSecrets? = nil
    ) {
        self.persistence = persistence
        self.discovery = discovery
        self.serverProfile = serverProfile
        self.serverSecrets = serverSecrets
        self.baseURLString = serverProfile?.baseURLString ?? ""
    }

    public convenience init(
        persistence: any PersistenceServicing,
        discovery: any DiscoveryServicing,
        resolvedModels: [ResolvedModel],
        customizations: [ModelCustomization] = [],
        preferences: UserPreferences = UserPreferences()
    ) {
        self.init(persistence: persistence, discovery: discovery)
        self.resolvedModels = resolvedModels
        self.customizations = customizations
        self.preferences = preferences
    }

    public var models: [ModelDescriptor] {
        get { resolvedModels.map(\.descriptor) }
        set {
            resolvedModels = newValue.map { descriptor in
                ResolvedModel(
                    descriptor: descriptor,
                    customization: customizations.first(where: { $0.rawModelID == descriptor.id })
                )
            }
        }
    }

    public var descriptors: [ModelDescriptor] {
        get { models }
        set { models = newValue }
    }

    public var modalityDefaults: ModalityDefaults {
        get { preferences.modalityDefaults }
        set {
            preferences.modalityDefaults = newValue
            preferences.updatedAt = Date()
        }
    }

    public var chatModels: [ResolvedModel] {
        resolvedModels.filter { !$0.isHidden && $0.isChatModel }
    }

    public var voiceAndImageModels: [ResolvedModel] {
        resolvedModels.filter { !$0.isHidden && $0.isVoiceOrImageModel }
    }

    /// Hidden is a settings classification as well as a menu-visibility flag:
    /// embedding/non-media models and explicitly hidden models appear here.
    public var hiddenModels: [ResolvedModel] {
        resolvedModels.filter { model in
            model.isHidden || (!model.isChatModel && !model.isVoiceOrImageModel)
        }
    }

    public var capabilitiesSnapshot: ServerCapabilitiesSnapshot {
        ServerCapabilitiesSnapshot(
            models: resolvedModels,
            modalityDefaults: preferences.modalityDefaults,
            health: health
        )
    }

    /// Supply persisted state without performing network I/O (used by bootstrap).
    public func configure(
        serverProfile: ServerProfile?,
        serverSecrets: ServerSecrets? = nil,
        customizations: [ModelCustomization]? = nil,
        preferences: UserPreferences? = nil
    ) {
        self.serverProfile = serverProfile
        self.serverSecrets = serverSecrets
        self.baseURLString = serverProfile?.baseURLString ?? ""
        if let customizations {
            self.customizations = customizations
            resolvedModels = resolvedModels.map { model in
                ResolvedModel(
                    descriptor: model.descriptor,
                    customization: customizations.first(where: { $0.rawModelID == model.id })
                )
            }
        }
        if let preferences { self.preferences = preferences }
    }

    /// Refresh discovery while retaining customizations for models that are
    /// temporarily absent. A failed refresh leaves the last good list intact.
    public func refreshModels() async {
        guard !isRefreshing else { return }
        let baseURL = serverProfile?.baseURLString ?? baseURLString
        guard !baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            errorMessage = "Connect to a server before refreshing models."
            return
        }
        isRefreshing = true
        errorMessage = nil
        defer { isRefreshing = false }
        do {
            var secrets = serverSecrets
            if secrets == nil {
                do {
                    secrets = try await persistence.loadServerSecrets()
                } catch {
                    secrets = nil
                }
            }
            let summary = try await discovery.testConnection(
                baseURL: baseURL,
                apiKey: secrets?.apiKey ?? apiKey,
                headers: secrets?.customHeaders ?? customHeaders,
                trustPin: trustSelfSignedCert
            )
            models = summary.models
            lastLatencyMs = summary.latencyMs
            markUndeterminedModalitiesAvailable()
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Marks any modality not currently degraded as available once discovery succeeds.
    public func markUndeterminedModalitiesAvailable() {
        for modality in FeatureModality.allCases {
            if case .degraded = health[modality] {
                continue
            }
            health[modality] = .available
        }
    }

    /// Save a complete editor draft and update the resolved snapshot immediately.
    public func saveCustomization(_ customization: ModelCustomization) async {
        var updated = customization
        let displayName = updated.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        updated.displayName = displayName.isEmpty ? updated.rawModelID : displayName
        updated.updatedAt = Date()
        if let index = customizations.firstIndex(where: { $0.rawModelID == updated.rawModelID }) {
            customizations[index] = updated
        } else {
            customizations.append(updated)
        }
        if let index = resolvedModels.firstIndex(where: { $0.id == updated.rawModelID }) {
            resolvedModels[index] = ResolvedModel(
                descriptor: resolvedModels[index].descriptor,
                customization: updated
            )
        }
        do {
            try await persistence.saveModelCustomizations(customizations)
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Remove one manual override, preserving name/icon/color/hidden settings.
    public func resetCapabilityOverride(modelID: String, capability: ModelCapability) async {
        guard var customization = customizations.first(where: { $0.rawModelID == modelID }) else { return }
        customization.capabilityOverrides.removeValue(forKey: capability)
        customization.updatedAt = Date()
        await saveCustomization(customization)
    }

    /// Set or clear the preferred model for a modality and persist preferences.
    public func setModalityDefault(modality: FeatureModality, modelID: String?) async {
        var defaults = preferences.modalityDefaults
        switch modality {
        case .chat, .vision:
            defaults.chatModelID = modelID
        case .dictation:
            defaults.dictationModelID = modelID
        case .speech:
            defaults.speechModelID = modelID
        case .imageGeneration:
            defaults.imageModelID = modelID
        case .realtime:
            defaults.realtimeModelID = modelID
        }
        preferences.modalityDefaults = defaults
        preferences.updatedAt = Date()
        do {
            try await persistence.savePreferences(preferences)
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
