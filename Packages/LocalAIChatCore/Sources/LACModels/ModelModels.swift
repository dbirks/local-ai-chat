import Foundation

public enum ModelCapability: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
    case chat = "chat"
    case vision = "vision"
    case tools = "tools"
    case reasoning = "reasoning"
    case dictation = "dictation"
    case speech = "speech"
    case imageGeneration = "imageGeneration"
    case realtime = "realtime"
    case hidden = "hidden"
}

public enum CapabilitySource: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
    case serverInfo = "serverInfo"
    case heuristic = "heuristic"
    case manual = "manual"
}

/// Icons are value types so a photo choice can be synced without UIKit types.
public enum ModelIcon: Codable, Equatable, Hashable, Sendable {
    case robot
    case sparkle
    case eye
    case code
    case bolt
    case leaf
    case cube
    case mountain
    case flame
    case photo(assetID: String)

    public var isPreset: Bool {
        switch self {
        case .photo(_):
            return false
        default:
            return true
        }
    }

    /// The nine built-in choices, including the custom robot glyph.
    public static var presetCases: [ModelIcon] {
        [.robot, .sparkle, .eye, .code, .bolt, .leaf, .cube, .mountain, .flame]
    }

    /// `nil` means that the UI should render the photo asset instead.
    public var sfSymbolName: String? {
        switch self {
        case .robot:
            return "custom.robot"
        case .sparkle:
            return "sparkles"
        case .eye:
            return "eye"
        case .code:
            return "chevron.left.forwardslash.chevron.right"
        case .bolt:
            return "bolt"
        case .leaf:
            return "leaf"
        case .cube:
            return "cube"
        case .mountain:
            return "mountain.2"
        case .flame:
            return "flame"
        case .photo(_):
            return nil
        }
    }
}

public enum ModelTileColor: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
    case gray = "gray"
    case purple = "purple"
    case blue = "blue"
    case teal = "teal"
    case green = "green"
    case orange = "orange"
}

public struct ModelDescriptor: Codable, Equatable, Hashable, Sendable, Identifiable {
    public var id: String
    public var ownedBy: String?
    public var detectedCapabilities: Set<ModelCapability>
    public var capabilitySources: [ModelCapability: CapabilitySource]
    public var contextWindow: Int?

    public init(
        id: String,
        ownedBy: String? = nil,
        detectedCapabilities: Set<ModelCapability> = [],
        capabilitySources: [ModelCapability: CapabilitySource] = [:],
        contextWindow: Int? = nil
    ) {
        self.id = id
        self.ownedBy = ownedBy
        self.detectedCapabilities = detectedCapabilities
        self.capabilitySources = capabilitySources
        self.contextWindow = contextWindow
    }

    // Enum-keyed dictionaries are encoded with stable raw-string keys. This
    // works identically with Foundation's JSON encoder on Apple platforms and Linux.
    private enum CodingKeys: String, CodingKey {
        case id, ownedBy, detectedCapabilities, capabilitySources, contextWindow
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        ownedBy = try container.decodeIfPresent(String.self, forKey: .ownedBy)
        let capabilities = try container.decodeIfPresent([ModelCapability].self, forKey: .detectedCapabilities) ?? []
        detectedCapabilities = Set(capabilities)
        let encodedSources = try container.decodeIfPresent([String: CapabilitySource].self, forKey: .capabilitySources) ?? [:]
        capabilitySources = encodedSources.reduce(into: [:]) { result, entry in
            guard let capability = ModelCapability(rawValue: entry.key) else { return }
            result[capability] = entry.value
        }
        contextWindow = try container.decodeIfPresent(Int.self, forKey: .contextWindow)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encodeIfPresent(ownedBy, forKey: .ownedBy)
        let capabilities = detectedCapabilities.sorted { $0.rawValue < $1.rawValue }
        try container.encode(capabilities, forKey: .detectedCapabilities)
        var sources: [String: CapabilitySource] = [:]
        for (capability, source) in capabilitySources {
            sources[capability.rawValue] = source
        }
        try container.encode(sources, forKey: .capabilitySources)
        try container.encodeIfPresent(contextWindow, forKey: .contextWindow)
    }
}

public struct ModelCustomization: Codable, Equatable, Hashable, Sendable, Identifiable {
    public var rawModelID: String
    public var displayName: String
    public var icon: ModelIcon
    public var color: ModelTileColor
    public var capabilityOverrides: [ModelCapability: Bool]
    public var hidden: Bool
    public var updatedAt: Date

    public var id: String { rawModelID }

    public init(
        rawModelID: String,
        displayName: String,
        icon: ModelIcon = .robot,
        color: ModelTileColor = .gray,
        capabilityOverrides: [ModelCapability: Bool] = [:],
        hidden: Bool = false,
        updatedAt: Date = Date()
    ) {
        self.rawModelID = rawModelID
        self.displayName = displayName
        self.icon = icon
        self.color = color
        self.capabilityOverrides = capabilityOverrides
        self.hidden = hidden
        self.updatedAt = updatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case rawModelID, displayName, icon, color, capabilityOverrides, hidden, updatedAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        rawModelID = try container.decode(String.self, forKey: .rawModelID)
        displayName = try container.decode(String.self, forKey: .displayName)
        icon = try container.decodeIfPresent(ModelIcon.self, forKey: .icon) ?? .robot
        color = try container.decodeIfPresent(ModelTileColor.self, forKey: .color) ?? .gray
        let encodedOverrides = try container.decodeIfPresent([String: Bool].self, forKey: .capabilityOverrides) ?? [:]
        capabilityOverrides = encodedOverrides.reduce(into: [:]) { result, entry in
            guard let capability = ModelCapability(rawValue: entry.key) else { return }
            result[capability] = entry.value
        }
        hidden = try container.decodeIfPresent(Bool.self, forKey: .hidden) ?? false
        updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(rawModelID, forKey: .rawModelID)
        try container.encode(displayName, forKey: .displayName)
        try container.encode(icon, forKey: .icon)
        try container.encode(color, forKey: .color)
        var overrides: [String: Bool] = [:]
        for (capability, enabled) in capabilityOverrides {
            overrides[capability.rawValue] = enabled
        }
        try container.encode(overrides, forKey: .capabilityOverrides)
        try container.encode(hidden, forKey: .hidden)
        try container.encode(updatedAt, forKey: .updatedAt)
    }
}

public struct ResolvedModel: Codable, Equatable, Hashable, Sendable, Identifiable {
    public var descriptor: ModelDescriptor
    public var customization: ModelCustomization?

    public init(descriptor: ModelDescriptor, customization: ModelCustomization? = nil) {
        self.descriptor = descriptor
        self.customization = customization
    }

    public var id: String { descriptor.id }

    public var displayName: String {
        customization?.displayName ?? descriptor.id
    }

    public var icon: ModelIcon {
        customization?.icon ?? .robot
    }

    public var color: ModelTileColor {
        customization?.color ?? .gray
    }

    /// User overrides are applied last, including an explicit hidden override.
    public var effectiveCapabilities: Set<ModelCapability> {
        var capabilities = descriptor.detectedCapabilities
        if let customization = customization {
            if customization.hidden {
                capabilities.insert(.hidden)
            } else {
                capabilities.remove(.hidden)
            }
            for (capability, enabled) in customization.capabilityOverrides {
                if enabled {
                    capabilities.insert(capability)
                } else {
                    capabilities.remove(capability)
                }
            }
        }
        return capabilities
    }

    public var isHidden: Bool {
        effectiveCapabilities.contains(.hidden)
    }

    /// An override is manual provenance even when its value is false.
    public func provenance(for capability: ModelCapability) -> CapabilitySource {
        if customization?.capabilityOverrides[capability] != nil {
            return .manual
        }
        if capability == .hidden, customization != nil {
            return .manual
        }
        return descriptor.capabilitySources[capability] ?? .heuristic
    }

    public var isChatModel: Bool {
        effectiveCapabilities.contains(.chat)
    }

    public var isVoiceOrImageModel: Bool {
        let voiceOrImageCapabilities: Set<ModelCapability> = [
            .dictation, .speech, .imageGeneration, .realtime
        ]
        return !effectiveCapabilities.isDisjoint(with: voiceOrImageCapabilities)
    }
}

public struct ModalityDefaults: Codable, Equatable, Hashable, Sendable {
    public var chatModelID: String?
    public var dictationModelID: String?
    public var speechModelID: String?
    public var speechVoiceID: String
    public var realtimeModelID: String?
    public var realtimeVoiceID: String
    public var imageModelID: String?

    public init(
        chatModelID: String? = nil,
        dictationModelID: String? = nil,
        speechModelID: String? = nil,
        speechVoiceID: String = "alloy",
        realtimeModelID: String? = nil,
        realtimeVoiceID: String = "alloy",
        imageModelID: String? = nil
    ) {
        self.chatModelID = chatModelID
        self.dictationModelID = dictationModelID
        self.speechModelID = speechModelID
        self.speechVoiceID = speechVoiceID
        self.realtimeModelID = realtimeModelID
        self.realtimeVoiceID = realtimeVoiceID
        self.imageModelID = imageModelID
    }
}

public enum AppearanceMode: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
    case system = "system"
    case dark = "dark"
    case light = "light"

    public var displayName: String {
        switch self {
        case .system:
            return "Match iPhone"
        case .dark:
            return "Dark"
        case .light:
            return "Light"
        }
    }
}

public struct UserPreferences: Codable, Equatable, Hashable, Sendable {
    public var modalityDefaults: ModalityDefaults
    public var appearance: AppearanceMode
    public var autoTitleWithFoundationModels: Bool
    public var updatedAt: Date

    public init(
        modalityDefaults: ModalityDefaults = ModalityDefaults(),
        appearance: AppearanceMode = .system,
        autoTitleWithFoundationModels: Bool = true,
        updatedAt: Date = Date()
    ) {
        self.modalityDefaults = modalityDefaults
        self.appearance = appearance
        self.autoTitleWithFoundationModels = autoTitleWithFoundationModels
        self.updatedAt = updatedAt
    }
}
