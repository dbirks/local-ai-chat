import Foundation
import LACModels

/// The subset of LiteLLM model metadata used by capability detection. Missing
/// values are unknown, not false; each explicit value is tracked separately.
public struct ServerModelInfo: Sendable, Equatable {
    public let mode: String?
    public let supportsVision: Bool?
    public let supportsFunctionCalling: Bool?
    public let supportsReasoning: Bool?
    public let contextWindow: Int?

    public init(
        mode: String? = nil,
        supportsVision: Bool? = nil,
        supportsFunctionCalling: Bool? = nil,
        supportsReasoning: Bool? = nil,
        contextWindow: Int? = nil
    ) {
        self.mode = mode
        self.supportsVision = supportsVision
        self.supportsFunctionCalling = supportsFunctionCalling
        self.supportsReasoning = supportsReasoning
        self.contextWindow = contextWindow
    }
}

/// A descriptive alias for callers that prefer the shorter metadata name.
public typealias ModelInfo = ServerModelInfo

public enum CapabilityDetector {
    private enum PrimaryCapability {
        case chat
        case hidden
        case dictation
        case speech
        case imageGeneration
        case realtime
    }

    /// Detects capabilities and records whether each value came from server
    /// metadata or from the raw model ID heuristic.
    public static func detect(
        id: String,
        info: ServerModelInfo? = nil,
        ownedBy: String? = nil
    ) -> ModelDescriptor {
        let detected = detectCapabilities(id: id, info: info)
        return ModelDescriptor(
            id: id,
            ownedBy: ownedBy,
            detectedCapabilities: detected.capabilities,
            capabilitySources: detected.sources,
            contextWindow: info?.contextWindow
        )
    }

    public static func detect(
        modelID: String,
        info: ServerModelInfo? = nil,
        ownedBy: String? = nil
    ) -> ModelDescriptor {
        detect(id: modelID, info: info, ownedBy: ownedBy)
    }

    public static func detect(
        id: String,
        serverInfo: ServerModelInfo?
    ) -> ModelDescriptor {
        detect(id: id, info: serverInfo)
    }

    public static func detectCapabilities(
        id: String,
        info: ServerModelInfo? = nil
    ) -> (capabilities: Set<ModelCapability>, sources: [ModelCapability: CapabilitySource]) {
        let normalizedID = normalizeID(id)
        let tokens = Set(normalizedID.split { $0 == "-" || $0 == "." || $0 == ":" || $0 == "/" }
            .map { String($0).lowercased() })
        var capabilities: Set<ModelCapability> = []
        var sources: [ModelCapability: CapabilitySource] = [:]

        let primary = primaryCapability(normalizedID: normalizedID, tokens: tokens)
        switch primary {
        case .chat:
            capabilities.insert(.chat)
            sources[.chat] = .heuristic
        case .hidden:
            capabilities.insert(.hidden)
            sources[.hidden] = .heuristic
        case .dictation:
            capabilities.insert(.dictation)
            sources[.dictation] = .heuristic
        case .speech:
            capabilities.insert(.speech)
            sources[.speech] = .heuristic
        case .imageGeneration:
            capabilities.insert(.imageGeneration)
            sources[.imageGeneration] = .heuristic
        case .realtime:
            capabilities.insert(.realtime)
            sources[.realtime] = .heuristic
        }

        // Reasoning and vision are independent hints and can coexist with a
        // primary modality. Token matching avoids false positives such as
        // "living" for the live-voice rule.
        if hasReasoningHint(normalizedID: normalizedID, tokens: tokens) {
            capabilities.insert(.reasoning)
            sources[.reasoning] = .heuristic
        }
        if hasVisionHint(normalizedID: normalizedID, tokens: tokens) {
            capabilities.insert(.vision)
            sources[.vision] = .heuristic
        }

        if let info {
            applyServerInfo(info, to: &capabilities, sources: &sources)
        }
        return (capabilities, sources)
    }

    public static func capabilities(for id: String, info: ServerModelInfo? = nil) -> Set<ModelCapability> {
        detectCapabilities(id: id, info: info).capabilities
    }

    private static func applyServerInfo(
        _ info: ServerModelInfo,
        to capabilities: inout Set<ModelCapability>,
        sources: inout [ModelCapability: CapabilitySource]
    ) {
        if let mode = info.mode?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            switch mode {
            case "chat", "completion":
                capabilities.insert(.chat)
                capabilities.remove(.hidden)
                sources[.chat] = .serverInfo
                sources[.hidden] = .serverInfo
            case "embedding", "embed", "rerank", "reranker":
                capabilities.insert(.hidden)
                capabilities.remove(.chat)
                sources[.hidden] = .serverInfo
                sources[.chat] = .serverInfo
            case "dictation", "transcription", "stt", "audio_transcription":
                capabilities.insert(.dictation)
                capabilities.remove(.chat)
                sources[.dictation] = .serverInfo
                sources[.chat] = .serverInfo
            case "speech", "tts", "text_to_speech":
                capabilities.insert(.speech)
                capabilities.remove(.chat)
                sources[.speech] = .serverInfo
                sources[.chat] = .serverInfo
            case "image", "image_generation", "images":
                capabilities.insert(.imageGeneration)
                capabilities.remove(.chat)
                sources[.imageGeneration] = .serverInfo
                sources[.chat] = .serverInfo
            case "realtime", "live":
                capabilities.insert(.realtime)
                sources[.realtime] = .serverInfo
            default:
                break
            }
        }

        setExplicitBoolean(
            info.supportsVision,
            capability: .vision,
            capabilities: &capabilities,
            sources: &sources
        )
        setExplicitBoolean(
            info.supportsFunctionCalling,
            capability: .tools,
            capabilities: &capabilities,
            sources: &sources
        )
        setExplicitBoolean(
            info.supportsReasoning,
            capability: .reasoning,
            capabilities: &capabilities,
            sources: &sources
        )
    }

    private static func setExplicitBoolean(
        _ value: Bool?,
        capability: ModelCapability,
        capabilities: inout Set<ModelCapability>,
        sources: inout [ModelCapability: CapabilitySource]
    ) {
        guard let value else { return }
        sources[capability] = .serverInfo
        if value {
            capabilities.insert(capability)
        } else {
            capabilities.remove(capability)
        }
    }

    private static func primaryCapability(normalizedID: String, tokens: Set<String>) -> PrimaryCapability {
        if normalizedID.contains("embed") || normalizedID.contains("rerank")
            || normalizedID.hasPrefix("bge") || normalizedID.hasPrefix("nomic-embed") {
            return .hidden
        }
        if ["whisper", "faster-whisper", "parakeet", "stt"].contains(where: normalizedID.hasPrefix) {
            return .dictation
        }
        if ["kokoro", "tts", "orpheus", "piper", "speech"].contains(where: normalizedID.hasPrefix) {
            return .speech
        }
        if ["flux", "sd", "dall-e", "gpt-image", "z-image", "qwen-image"].contains(where: normalizedID.hasPrefix) {
            return .imageGeneration
        }
        if normalizedID.contains("realtime") || tokens.contains("live")
            || normalizedID.hasPrefix("livevoice") || normalizedID.hasPrefix("live-stream") {
            return .realtime
        }
        return .chat
    }

    private static func hasReasoningHint(normalizedID: String, tokens: Set<String>) -> Bool {
        let reasoningTokens: Set<String> = ["r1", "qwq", "o1", "o3", "o4", "thinking", "reasoner"]
        return !reasoningTokens.isDisjoint(with: tokens)
            || normalizedID.contains("thinking")
            || normalizedID.contains("reasoner")
    }
    
    private static func hasVisionHint(normalizedID: String, tokens: Set<String>) -> Bool {
        if tokens.contains("vl") || tokens.contains("vlm") || tokens.contains("vision")
            || tokens.contains("4o") || tokens.contains("qwen3") {
            return true
        }
        return normalizedID.hasPrefix("vl-") || normalizedID.hasPrefix("vlm-")
            || normalizedID.contains("pixtral") || normalizedID.contains("llava")
            || normalizedID.contains("gemma-3") || normalizedID.hasPrefix("qwen3")
    }

    private static func normalizeID(_ id: String) -> String {
        var value = id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let providerPrefixes = [
            "openai", "litellm", "ollama", "hosted_vllm", "hosted-vllm",
            "vllm", "localai", "speaches"
        ]
        for prefix in providerPrefixes where value.hasPrefix(prefix + "/") {
            value = String(value.dropFirst(prefix.count + 1))
            break
        }
        return value.replacingOccurrences(of: "_", with: "-")
    }
}
