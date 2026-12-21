import Foundation

public enum FeatureModality: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
    case chat = "chat"
    case vision = "vision"
    case dictation = "dictation"
    case speech = "speech"
    case imageGeneration = "imageGeneration"
    case realtime = "realtime"
}

public enum ModalityHealth: Codable, Equatable, Hashable, Sendable {
    case available
    case degraded(message: String, since: Date)
    case unavailable
}

/// A pure snapshot used by the UI to decide which controls may be shown.
///
/// A missing health entry is unknown, not healthy. This is intentional: optional
/// controls require positive `.available` evidence. `.degraded` and `.unavailable`
/// hide only their own control; an unavailable chat endpoint also suppresses all
/// remote modalities. `chatModelCount` remains a metadata count so a model menu can
/// explain why chat is unavailable without inventing a new model.
public struct ServerCapabilitiesSnapshot: Codable, Equatable, Hashable, Sendable {
    public var models: [ResolvedModel]
    public var modalityDefaults: ModalityDefaults
    public var health: [FeatureModality: ModalityHealth]

    public init(
        models: [ResolvedModel] = [],
        modalityDefaults: ModalityDefaults = ModalityDefaults(),
        health: [FeatureModality: ModalityHealth] = [:]
    ) {
        self.models = models
        self.modalityDefaults = modalityDefaults
        self.health = health
    }

    public init(
        resolvedModels: [ResolvedModel],
        modalityDefaults: ModalityDefaults = ModalityDefaults(),
        health: [FeatureModality: ModalityHealth] = [:]
    ) {
        self.init(models: resolvedModels, modalityDefaults: modalityDefaults, health: health)
    }

    public var resolvedModels: [ResolvedModel] {
        get { models }
        set { models = newValue }
    }

    private var visibleModels: [ResolvedModel] {
        models.filter { !$0.isHidden }
    }

    private var chatModels: [ResolvedModel] {
        visibleModels.filter { $0.isChatModel }
    }

    public var chatModelCount: Int {
        chatModels.count
    }

    private func isAvailable(_ modality: FeatureModality) -> Bool {
        health[modality] == .available
    }

    public var hasChat: Bool {
        isAvailable(.chat) && !chatModels.isEmpty
    }

    public var hasVision: Bool {
        hasChat && isAvailable(.vision) && visibleModels.contains { model in
            model.isChatModel && model.effectiveCapabilities.contains(.vision)
        }
    }

    public var hasDictation: Bool {
        hasChat && isAvailable(.dictation) && visibleModels.contains { model in
            model.effectiveCapabilities.contains(.dictation)
        }
    }

    public var hasSpeech: Bool {
        hasChat && isAvailable(.speech) && visibleModels.contains { model in
            model.effectiveCapabilities.contains(.speech)
        }
    }

    public var hasImageGeneration: Bool {
        hasChat && isAvailable(.imageGeneration) && visibleModels.contains { model in
            model.effectiveCapabilities.contains(.imageGeneration)
        }
    }

    public var hasRealtime: Bool {
        hasChat && isAvailable(.realtime) && visibleModels.contains { model in
            model.effectiveCapabilities.contains(.realtime)
        }
    }

    private func candidates(for modality: FeatureModality) -> [ResolvedModel] {
        switch modality {
        case .chat:
            return chatModels
        case .vision:
            return visibleModels.filter { model in
                model.isChatModel && model.effectiveCapabilities.contains(.vision)
            }
        case .dictation:
            return visibleModels.filter { $0.effectiveCapabilities.contains(.dictation) }
        case .speech:
            return visibleModels.filter { $0.effectiveCapabilities.contains(.speech) }
        case .imageGeneration:
            return visibleModels.filter { $0.effectiveCapabilities.contains(.imageGeneration) }
        case .realtime:
            return visibleModels.filter { $0.effectiveCapabilities.contains(.realtime) }
        }
    }

    private func isAvailable(for modality: FeatureModality) -> Bool {
        switch modality {
        case .chat:
            return hasChat
        case .vision:
            return hasVision
        case .dictation:
            return hasDictation
        case .speech:
            return hasSpeech
        case .imageGeneration:
            return hasImageGeneration
        case .realtime:
            return hasRealtime
        }
    }

    private func preferredModelID(for modality: FeatureModality) -> String? {
        switch modality {
        case .chat, .vision:
            return modalityDefaults.chatModelID
        case .dictation:
            return modalityDefaults.dictationModelID
        case .speech:
            return modalityDefaults.speechModelID
        case .imageGeneration:
            return modalityDefaults.imageModelID
        case .realtime:
            return modalityDefaults.realtimeModelID
        }
    }

    /// Returns the preferred configured model when it is visible and capable;
    /// otherwise falls back to the first compatible model in discovery order.
    public func effectiveModelID(for modality: FeatureModality) -> String? {
        guard isAvailable(for: modality) else { return nil }
        let compatibleModels = candidates(for: modality)
        if let preferredID = preferredModelID(for: modality),
           compatibleModels.contains(where: { $0.id == preferredID }) {
            return preferredID
        }
        return compatibleModels.first?.id
    }

    private enum CodingKeys: String, CodingKey {
        case models, modalityDefaults, health
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        models = try container.decodeIfPresent([ResolvedModel].self, forKey: .models) ?? []
        modalityDefaults = try container.decodeIfPresent(ModalityDefaults.self, forKey: .modalityDefaults) ?? ModalityDefaults()
        let encodedHealth = try container.decodeIfPresent([String: ModalityHealth].self, forKey: .health) ?? [:]
        health = encodedHealth.reduce(into: [:]) { result, entry in
            guard let modality = FeatureModality(rawValue: entry.key) else { return }
            result[modality] = entry.value
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(models, forKey: .models)
        try container.encode(modalityDefaults, forKey: .modalityDefaults)
        var encodedHealth: [String: ModalityHealth] = [:]
        for (modality, value) in health {
            encodedHealth[modality.rawValue] = value
        }
        try container.encode(encodedHealth, forKey: .health)
    }
}
