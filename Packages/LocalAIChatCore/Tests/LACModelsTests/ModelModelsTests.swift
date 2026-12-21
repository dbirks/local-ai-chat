import Foundation
import Testing
import LACModels

@Suite("Model contract models")
struct ModelModelsTests {
    @Test func iconAndColorContracts() throws {
        #expect(ModelCapability.allCases.count == 9)
        #expect(ModelTileColor.allCases.count == 6)
        #expect(ModelIcon.presetCases.count == 9)
        #expect(ModelIcon.presetCases.allSatisfy { $0.isPreset })
        #expect(ModelIcon.robot.sfSymbolName == "custom.robot")
        #expect(ModelIcon.sparkle.sfSymbolName == "sparkles")
        #expect(ModelIcon.code.sfSymbolName == "chevron.left.forwardslash.chevron.right")
        #expect(ModelIcon.mountain.sfSymbolName == "mountain.2")

        let photo = ModelIcon.photo(assetID: "asset-1")
        #expect(!photo.isPreset)
        #expect(photo.sfSymbolName == nil)
        #expect(try roundTrip(photo) == photo)
    }

    @Test func resolvedModelAppliesOverridesAndProvenance() {
        let descriptor = ModelDescriptor(
            id: "qwen3",
            ownedBy: "local",
            detectedCapabilities: [.chat, .vision],
            capabilitySources: [.chat: .serverInfo, .vision: .heuristic],
            contextWindow: 32_768
        )
        let customization = ModelCustomization(
            rawModelID: "qwen3",
            displayName: "Qwen",
            icon: .sparkle,
            color: .purple,
            capabilityOverrides: [.vision: false, .tools: true],
            hidden: false,
            updatedAt: fixtureDate
        )
        let resolved = ResolvedModel(descriptor: descriptor, customization: customization)

        #expect(resolved.id == "qwen3")
        #expect(resolved.displayName == "Qwen")
        #expect(resolved.icon == .sparkle)
        #expect(resolved.color == .purple)
        #expect(resolved.effectiveCapabilities == Set<ModelCapability>([.chat, .tools]))
        #expect(!resolved.effectiveCapabilities.contains(.vision))
        #expect(resolved.provenance(for: .chat) == .serverInfo)
        #expect(resolved.provenance(for: .vision) == .manual)
        #expect(resolved.provenance(for: .tools) == .manual)
        #expect(resolved.isChatModel)
        #expect(!resolved.isVoiceOrImageModel)
    }

    @Test func hiddenAndVoiceCapabilitiesAreIndependent() {
        let descriptor = ModelDescriptor(
            id: "whisper",
            detectedCapabilities: [.dictation, .hidden]
        )
        let customization = ModelCustomization(
            rawModelID: "whisper",
            displayName: "Whisper",
            hidden: false
        )
        let visible = ResolvedModel(descriptor: descriptor, customization: customization)
        #expect(!visible.isHidden)
        #expect(visible.isVoiceOrImageModel)
        #expect(visible.provenance(for: .hidden) == .manual)

        var hiddenCustomization = customization
        hiddenCustomization.hidden = true
        let hidden = ResolvedModel(descriptor: descriptor, customization: hiddenCustomization)
        #expect(hidden.isHidden)
        #expect(hidden.effectiveCapabilities.contains(.hidden))
    }

    @Test func modelDictionariesAndResolvedModelsRoundTrip() throws {
        let descriptor = ModelDescriptor(
            id: "flux",
            detectedCapabilities: [.imageGeneration],
            capabilitySources: [.imageGeneration: .serverInfo]
        )
        let customization = ModelCustomization(
            rawModelID: "flux",
            displayName: "FLUX",
            icon: .photo(assetID: "photo-1"),
            color: .orange,
            capabilityOverrides: [.imageGeneration: true, .chat: false],
            updatedAt: fixtureDate
        )
        let resolved = ResolvedModel(descriptor: descriptor, customization: customization)
        #expect(try roundTrip(descriptor) == descriptor)
        #expect(try roundTrip(customization) == customization)
        #expect(try roundTrip(resolved) == resolved)

        let data = try JSONEncoder().encode(descriptor)
        let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let sources = object?["capabilitySources"] as? [String: Any]
        #expect(sources?["imageGeneration"] != nil)
    }

    @Test func preferencesRoundTrip() throws {
        let defaults = ModalityDefaults(
            chatModelID: "chat",
            dictationModelID: "whisper",
            speechModelID: "kokoro",
            speechVoiceID: "af_heart",
            realtimeModelID: "realtime",
            realtimeVoiceID: "alloy",
            imageModelID: "flux"
        )
        let preferences = UserPreferences(
            modalityDefaults: defaults,
            appearance: .dark,
            autoTitleWithFoundationModels: false,
            updatedAt: fixtureDate
        )
        #expect(try roundTrip(preferences) == preferences)
        #expect(AppearanceMode.system.displayName == "Match iPhone")
        #expect(ModalityDefaults().speechVoiceID == "alloy")
    }
}
