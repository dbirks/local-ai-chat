import Foundation
import Testing
import LACModels

@Suite("Server capability snapshot")
struct CapabilitySnapshotTests {
    private func makeModels() -> [ResolvedModel] {
        [
            resolvedModel("chat", [.chat, .vision]),
            resolvedModel("chat-plain", [.chat]),
            resolvedModel("hidden-chat", [.chat], hidden: true),
            resolvedModel("whisper", [.dictation]),
            resolvedModel("kokoro", [.speech]),
            resolvedModel("flux", [.imageGeneration]),
            resolvedModel("realtime", [.realtime])
        ]
    }

    private func availableHealth() -> [FeatureModality: ModalityHealth] {
        [
            .chat: .available,
            .vision: .available,
            .dictation: .available,
            .speech: .available,
            .imageGeneration: .available,
            .realtime: .available
        ]
    }

    private func makeSnapshot() -> ServerCapabilitiesSnapshot {
        let defaults = ModalityDefaults(
            chatModelID: "chat-plain",
            dictationModelID: "missing",
            speechModelID: "kokoro",
            realtimeModelID: "realtime",
            imageModelID: "flux"
        )
        return ServerCapabilitiesSnapshot(
            models: makeModels(),
            modalityDefaults: defaults,
            health: availableHealth()
        )
    }

    @Test func availableCapabilitiesAndEffectiveModels() {
        let snapshot = makeSnapshot()
        #expect(snapshot.chatModelCount == 2)
        #expect(snapshot.hasChat)
        #expect(snapshot.hasVision)
        #expect(snapshot.hasDictation)
        #expect(snapshot.hasSpeech)
        #expect(snapshot.hasImageGeneration)
        #expect(snapshot.hasRealtime)

        #expect(snapshot.effectiveModelID(for: .chat) == "chat-plain")
        #expect(snapshot.effectiveModelID(for: .vision) == "chat")
        #expect(snapshot.effectiveModelID(for: .dictation) == "whisper")
        #expect(snapshot.effectiveModelID(for: .speech) == "kokoro")
        #expect(snapshot.effectiveModelID(for: .imageGeneration) == "flux")
        #expect(snapshot.effectiveModelID(for: .realtime) == "realtime")
        #expect(snapshot.effectiveModelID(for: .chat) != "hidden-chat")
    }

    @Test func degradedModalityDoesNotDisableOtherModalities() {
        var snapshot = makeSnapshot()
        snapshot.health[.dictation] = .degraded(message: "503", since: fixtureDate)

        #expect(snapshot.hasChat)
        #expect(!snapshot.hasDictation)
        #expect(snapshot.hasSpeech)
        #expect(snapshot.hasRealtime)
        #expect(snapshot.effectiveModelID(for: .dictation) == nil)
        #expect(snapshot.effectiveModelID(for: .speech) == "kokoro")
    }

    @Test func chatOutageHidesRemoteControlsButKeepsMetadataCount() {
        var snapshot = makeSnapshot()
        snapshot.health[.chat] = .unavailable

        #expect(!snapshot.hasChat)
        #expect(!snapshot.hasVision)
        #expect(!snapshot.hasDictation)
        #expect(!snapshot.hasSpeech)
        #expect(!snapshot.hasImageGeneration)
        #expect(!snapshot.hasRealtime)
        #expect(snapshot.chatModelCount == 2)
        #expect(snapshot.effectiveModelID(for: .chat) == nil)
        #expect(snapshot.effectiveModelID(for: .realtime) == nil)
    }

    @Test func unknownHealthAndEmptyModelsAreNotAdvertised() {
        let unknown = ServerCapabilitiesSnapshot(models: makeModels())
        #expect(unknown.chatModelCount == 2)
        #expect(!unknown.hasChat)
        #expect(!unknown.hasDictation)

        let empty = ServerCapabilitiesSnapshot(health: availableHealth())
        #expect(empty.chatModelCount == 0)
        #expect(!empty.hasChat)
        #expect(!empty.hasVision)
        #expect(empty.effectiveModelID(for: .chat) == nil)
    }

    @Test func snapshotRoundTripsWithEnumKeyedHealth() throws {
        var snapshot = makeSnapshot()
        snapshot.health[.speech] = .degraded(message: "retry later", since: fixtureDate)
        #expect(try roundTrip(snapshot) == snapshot)
    }
}
