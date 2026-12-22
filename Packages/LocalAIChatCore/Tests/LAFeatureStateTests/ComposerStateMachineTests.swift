import Foundation
import Testing
import LACModels
import LAFeatureState

// MARK: - Fixtures

private func model(_ id: String, _ capabilities: Set<ModelCapability>) -> ResolvedModel {
    ResolvedModel(descriptor: ModelDescriptor(id: id, detectedCapabilities: capabilities))
}

private func availableHealth(_ modalities: FeatureModality...) -> [FeatureModality: ModalityHealth] {
    Dictionary(uniqueKeysWithValues: modalities.map { ($0, ModalityHealth.available) })
}

private struct CapabilityProfile {
    let name: String
    let capabilities: ServerCapabilitiesSnapshot
}

private let capabilityProfiles: [CapabilityProfile] = [
    .init(name: "chatOnly", capabilities: ServerCapabilitiesSnapshot(
        models: [model("qwen", [.chat])],
        health: availableHealth(.chat)
    )),
    .init(name: "+stt", capabilities: ServerCapabilitiesSnapshot(
        models: [model("qwen", [.chat]), model("whisper", [.dictation])],
        health: availableHealth(.chat, .dictation)
    )),
    .init(name: "+stt+images", capabilities: ServerCapabilitiesSnapshot(
        models: [
            model("qwen", [.chat]),
            model("whisper", [.dictation]),
            model("flux", [.imageGeneration]),
        ],
        health: availableHealth(.chat, .dictation, .imageGeneration)
    )),
    .init(name: "+realtime", capabilities: ServerCapabilitiesSnapshot(
        models: [model("qwen", [.chat]), model("realtime", [.realtime])],
        health: availableHealth(.chat, .realtime)
    )),
    .init(name: "all", capabilities: ServerCapabilitiesSnapshot(
        models: [
            model("qwen", [.chat, .vision]),
            model("whisper", [.dictation]),
            model("kokoro", [.speech]),
            model("flux", [.imageGeneration]),
            model("realtime", [.realtime]),
        ],
        health: availableHealth(.chat, .vision, .dictation, .speech, .imageGeneration, .realtime)
    )),
]

private struct Scenario {
    let name: String
    let input: ComposerInputState
    let isOffline: Bool
    let isReadOnly: Bool
    let isStreaming: Bool
}

private func attachment(_ index: Int) -> MessageAttachment {
    MessageAttachment(
        kind: .image,
        filename: "photo-\(index).jpg",
        mimeType: "image/jpeg",
        localAssetID: "asset-\(index)",
        byteCount: 1024
    )
}

private let interactionScenarios: [Scenario] = [
    Scenario(name: "idle", input: ComposerInputState(),
             isOffline: false, isReadOnly: false, isStreaming: false),
    Scenario(name: "focusedEmpty", input: ComposerInputState(isFocused: true),
             isOffline: false, isReadOnly: false, isStreaming: false),
    Scenario(name: "focusedWithText", input: ComposerInputState(text: "hello"),
             isOffline: false, isReadOnly: false, isStreaming: false),
    Scenario(name: "streaming", input: ComposerInputState(text: "hello", isFocused: true),
             isOffline: false, isReadOnly: false, isStreaming: true),
    Scenario(name: "imageMode", input: ComposerInputState(text: "a cat", isFocused: true, isImageMode: true),
             isOffline: false, isReadOnly: false, isStreaming: false),
    Scenario(name: "offline", input: ComposerInputState(isFocused: true),
             isOffline: true, isReadOnly: false, isStreaming: false),
    Scenario(name: "readOnly", input: ComposerInputState(text: "hello", isFocused: true),
             isOffline: false, isReadOnly: true, isStreaming: false),
    Scenario(name: "maxAttachments",
             input: ComposerInputState(attachments: (0..<4).map(attachment)),
             isOffline: false, isReadOnly: false, isStreaming: false),
]

// MARK: - Exhaustive matrix

@Test func progressiveDisclosureMatrixHoldsAcrossAllCapabilityAndInteractionCombos() {
    for profile in capabilityProfiles {
        for scenario in interactionScenarios {
            let context = "\(profile.name)/\(scenario.name)"
            let presentation = ComposerStateMachine.derive(
                input: scenario.input,
                capabilities: profile.capabilities,
                isOffline: scenario.isOffline,
                isReadOnly: scenario.isReadOnly,
                isStreaming: scenario.isStreaming
            )

            // The strict invariant: the idle row never exceeds 3 elements.
            #expect(presentation.idleRowElementCount <= 3, "idle row invariant violated for \(context)")

            // `+` button rule.
            let expectedPlus =
                (profile.capabilities.hasVision || profile.capabilities.hasImageGeneration)
                && !scenario.isOffline && !scenario.isReadOnly
            #expect(presentation.showPlusButton == expectedPlus, "showPlusButton wrong for \(context)")

            // Mic rule.
            let expectedMic = profile.capabilities.hasDictation
                && !scenario.isOffline && !scenario.isReadOnly
                && !scenario.input.isImageMode && !scenario.isStreaming
            #expect(presentation.showMicButton == expectedMic, "showMicButton wrong for \(context)")
            #expect(
                presentation.showInlineMic == (expectedMic && !scenario.input.isCardOpen),
                "showInlineMic wrong for \(context)"
            )

            // Primary action precedence: stop > readOnly > send > liveVoice > none.
            let expectedPrimary: ComposerPrimaryAction
            if scenario.isStreaming {
                expectedPrimary = .stop
            } else if scenario.isReadOnly {
                expectedPrimary = .none
            } else if scenario.input.hasTextOrAttachments {
                expectedPrimary = .send
            } else if profile.capabilities.hasRealtime && !scenario.isOffline && !scenario.input.isImageMode {
                expectedPrimary = .liveVoice
            } else {
                expectedPrimary = .none
            }
            #expect(presentation.primaryAction == expectedPrimary, "primaryAction wrong for \(context)")

            // Chip rules.
            #expect(presentation.showModelChip == scenario.input.isCardOpen, "showModelChip wrong for \(context)")
            let expectedInteractive = scenario.input.isImageMode
                ? profile.capabilities.models.filter {
                    !$0.isHidden && $0.effectiveCapabilities.contains(.imageGeneration)
                }.count > 1
                : profile.capabilities.chatModelCount > 1
            #expect(presentation.isModelChipInteractive == expectedInteractive, "isModelChipInteractive wrong for \(context)")

            // Read-only hides the composer entirely.
            #expect(presentation.isComposerHiddenForReadOnly == scenario.isReadOnly, "readOnly hiding wrong for \(context)")

            // Attachment cap.
            #expect(
                presentation.canAddMoreAttachments == (scenario.input.attachments.count < 4),
                "canAddMoreAttachments wrong for \(context)"
            )

            // Never show dead controls for read-only chats.
            if scenario.isReadOnly {
                #expect(!presentation.showPlusButton, "plus shown read-only for \(context)")
                #expect(!presentation.showMicButton, "mic shown read-only for \(context)")
                #expect(presentation.plusMenuItems.isEmpty, "plus menu shown read-only for \(context)")
            }

            // Offline hides mic, live voice, and image mode; text still queues.
            if scenario.isOffline {
                #expect(!presentation.showMicButton, "mic shown offline for \(context)")
                #expect(!presentation.showInlineMic, "inline mic shown offline for \(context)")
                #expect(!presentation.plusMenuItems.contains(.createImage), "create image offered offline for \(context)")
                #expect(!presentation.plusMenuItems.contains(.photo), "photo offered offline for \(context)")
                #expect(presentation.primaryAction != .liveVoice, "live voice offered offline for \(context)")
            }
        }
    }
}

// MARK: - Targeted rules

@Test func idleRowHoldsAtMostThreeElementsForEveryProfile() {
    for profile in capabilityProfiles {
        let idle = ComposerStateMachine.derive(
            input: ComposerInputState(),
            capabilities: profile.capabilities,
            isOffline: false, isReadOnly: false, isStreaming: false
        )
        #expect(idle.idleRowElementCount <= 3, "\(profile.name) idle row exceeds 3 elements")
    }
    // The richest profile fills the row exactly: `+` + field + Live Voice.
    let all = capabilityProfiles.last!
    let idleAll = ComposerStateMachine.derive(
        input: ComposerInputState(),
        capabilities: all.capabilities,
        isOffline: false, isReadOnly: false, isStreaming: false
    )
    #expect(idleAll.idleRowElementCount == 3)
    #expect(idleAll.showPlusButton)
    #expect(idleAll.showInlineMic)
    #expect(idleAll.primaryAction == .liveVoice)
    #expect(!idleAll.showModelChip, "model chip must never appear in the idle row")
}

@Test func liveVoiceMorphsToSendAsSoonAsThereIsText() {
    let realtime = capabilityProfiles.first { $0.name == "+realtime" }!
    let idle = ComposerStateMachine.derive(
        input: ComposerInputState(), capabilities: realtime.capabilities,
        isOffline: false, isReadOnly: false, isStreaming: false
    )
    #expect(idle.primaryAction == .liveVoice)
    let typed = ComposerStateMachine.derive(
        input: ComposerInputState(text: "hi", isFocused: true), capabilities: realtime.capabilities,
        isOffline: false, isReadOnly: false, isStreaming: false
    )
    #expect(typed.primaryAction == .send)
    let attachmentOnly = ComposerStateMachine.derive(
        input: ComposerInputState(attachments: [attachment(0)], isFocused: true),
        capabilities: realtime.capabilities,
        isOffline: false, isReadOnly: false, isStreaming: false
    )
    #expect(attachmentOnly.primaryAction == .send, "an attachment alone is sendable content")
}

@Test func offlineWithTextQueuesAsSendAndEmptyOfflineHidesPrimary() {
    let all = capabilityProfiles.last!
    let offlineText = ComposerStateMachine.derive(
        input: ComposerInputState(text: "queued up", isFocused: true),
        capabilities: all.capabilities,
        isOffline: true, isReadOnly: false, isStreaming: false
    )
    #expect(offlineText.primaryAction == .send, "offline text must queue via Send")
    #expect(offlineText.fieldPlaceholder == "Write now, it’ll send later")
    let offlineEmpty = ComposerStateMachine.derive(
        input: ComposerInputState(isFocused: true),
        capabilities: all.capabilities,
        isOffline: true, isReadOnly: false, isStreaming: false
    )
    #expect(offlineEmpty.primaryAction == .none)
}

@Test func streamingStopWinsOverSendLiveVoiceAndReadOnly() {
    let all = capabilityProfiles.last!
    let streamingWithText = ComposerStateMachine.derive(
        input: ComposerInputState(text: "hi", isFocused: true),
        capabilities: all.capabilities,
        isOffline: false, isReadOnly: false, isStreaming: true
    )
    #expect(streamingWithText.primaryAction == .stop)
    let streamingEmpty = ComposerStateMachine.derive(
        input: ComposerInputState(),
        capabilities: all.capabilities,
        isOffline: false, isReadOnly: false, isStreaming: true
    )
    #expect(streamingEmpty.primaryAction == .stop, "Stop must never fall back to Live Voice")
    let streamingOffline = ComposerStateMachine.derive(
        input: ComposerInputState(text: "hi"),
        capabilities: all.capabilities,
        isOffline: true, isReadOnly: false, isStreaming: true
    )
    #expect(streamingOffline.primaryAction == .stop, "an active request stays cancellable offline")
    let streamingReadOnly = ComposerStateMachine.derive(
        input: ComposerInputState(text: "hi"),
        capabilities: all.capabilities,
        isOffline: false, isReadOnly: true, isStreaming: true
    )
    #expect(streamingReadOnly.primaryAction == .stop)
}

@Test func imageModeNeverFallsBackToLiveVoiceAndOwnsTheChip() {
    let all = capabilityProfiles.last!
    let emptyPrompt = ComposerStateMachine.derive(
        input: ComposerInputState(isFocused: true, isImageMode: true),
        capabilities: all.capabilities,
        isOffline: false, isReadOnly: false, isStreaming: false
    )
    #expect(emptyPrompt.primaryAction == .none)
    #expect(!emptyPrompt.showMicButton, "mic is hidden in image mode")
    let prompt = ComposerStateMachine.derive(
        input: ComposerInputState(text: "a cat", isFocused: true, isImageMode: true),
        capabilities: all.capabilities,
        isOffline: false, isReadOnly: false, isStreaming: false
    )
    #expect(prompt.primaryAction == .send, "image-mode prompt sends as Create image")
}

@Test func chipInteractivityDependsOnModelChoicePerMode() {
    let singleImage: ServerCapabilitiesSnapshot = ServerCapabilitiesSnapshot(
        models: [model("qwen", [.chat]), model("flux", [.imageGeneration])],
        health: availableHealth(.chat, .imageGeneration)
    )
    let twoImage: ServerCapabilitiesSnapshot = ServerCapabilitiesSnapshot(
        models: [
            model("qwen", [.chat]),
            model("flux", [.imageGeneration]),
            model("sdxl", [.imageGeneration]),
        ],
        health: availableHealth(.chat, .imageGeneration)
    )
    let chatOnly = ComposerStateMachine.derive(
        input: ComposerInputState(isFocused: true),
        capabilities: singleImage, isOffline: false, isReadOnly: false, isStreaming: false
    )
    #expect(!chatOnly.isModelChipInteractive, "single chat model shows chip without menu")
    let imageModeSingle = ComposerStateMachine.derive(
        input: ComposerInputState(isFocused: true, isImageMode: true),
        capabilities: singleImage, isOffline: false, isReadOnly: false, isStreaming: false
    )
    #expect(!imageModeSingle.isModelChipInteractive, "single image model is not interactive")
    let imageModeTwo = ComposerStateMachine.derive(
        input: ComposerInputState(isFocused: true, isImageMode: true),
        capabilities: twoImage, isOffline: false, isReadOnly: false, isStreaming: false
    )
    #expect(imageModeTwo.isModelChipInteractive, "multiple image models open the picker")
    let twoChat: ServerCapabilitiesSnapshot = ServerCapabilitiesSnapshot(
        models: [model("qwen", [.chat]), model("llama", [.chat])],
        health: availableHealth(.chat)
    )
    let chatChoice = ComposerStateMachine.derive(
        input: ComposerInputState(isFocused: true),
        capabilities: twoChat, isOffline: false, isReadOnly: false, isStreaming: false
    )
    #expect(chatChoice.isModelChipInteractive)
}

@Test func alwaysExpandedLayoutShowsTheOpenCardWithoutFocus() {
    let all = capabilityProfiles.last!
    let expanded = ComposerStateMachine.derive(
        input: ComposerInputState(isAlwaysExpanded: true),
        capabilities: all.capabilities,
        isOffline: false, isReadOnly: false, isStreaming: false
    )
    #expect(expanded.showModelChip, "iPad always shows the chip")
    #expect(!expanded.showInlineMic, "expanded card uses the row mic, not the inline mic")
    #expect(expanded.primaryAction == .liveVoice)
}

@Test func attachmentCapStopsAtFour() {
    let all = capabilityProfiles.last!
    let three = ComposerStateMachine.derive(
        input: ComposerInputState(attachments: (0..<3).map(attachment), isFocused: true),
        capabilities: all.capabilities,
        isOffline: false, isReadOnly: false, isStreaming: false
    )
    #expect(three.canAddMoreAttachments)
    let four = ComposerStateMachine.derive(
        input: ComposerInputState(attachments: (0..<4).map(attachment), isFocused: true),
        capabilities: all.capabilities,
        isOffline: false, isReadOnly: false, isStreaming: false
    )
    #expect(!four.canAddMoreAttachments)
    #expect(four.primaryAction == .send)
}

@Test func plusMenuFiltersUnsupportedAndOfflineEntries() {
    let all = capabilityProfiles.last!
    let online = ComposerStateMachine.derive(
        input: ComposerInputState(isFocused: true),
        capabilities: all.capabilities,
        isOffline: false, isReadOnly: false, isStreaming: false
    )
    #expect(online.plusMenuItems == [.createImage, .photo, .file])
    #expect(online.canCreateImage && online.canAttachPhoto && online.canAttachFile)

    let imagesOnly = capabilityProfiles.first { $0.name == "+stt+images" }!
    let imagesOnline = ComposerStateMachine.derive(
        input: ComposerInputState(isFocused: true),
        capabilities: imagesOnly.capabilities,
        isOffline: false, isReadOnly: false, isStreaming: false
    )
    #expect(imagesOnline.plusMenuItems == [.createImage], "no vision means no Photo/File entries")
    #expect(!imagesOnline.canAttachPhoto)

    let offlineAll = ComposerStateMachine.derive(
        input: ComposerInputState(isFocused: true),
        capabilities: all.capabilities,
        isOffline: true, isReadOnly: false, isStreaming: false
    )
    #expect(!offlineAll.showPlusButton, "strict rule: no `+` while offline")
    #expect(!offlineAll.plusMenuItems.contains(.createImage))
    #expect(!offlineAll.plusMenuItems.contains(.photo))

    let chatOnly = capabilityProfiles.first { $0.name == "chatOnly" }!
    let chatPresentation = ComposerStateMachine.derive(
        input: ComposerInputState(text: "hi", isFocused: true),
        capabilities: chatOnly.capabilities,
        isOffline: false, isReadOnly: false, isStreaming: false
    )
    #expect(!chatPresentation.showPlusButton)
    #expect(chatPresentation.plusMenuItems.isEmpty)
    #expect(chatPresentation.fieldPlaceholder == "Ask anything")
}

@Test func readOnlyHidesComposerAndEveryControl() {
    let all = capabilityProfiles.last!
    let readOnly = ComposerStateMachine.derive(
        input: ComposerInputState(text: "hello", isFocused: true),
        capabilities: all.capabilities,
        isOffline: false, isReadOnly: true, isStreaming: false
    )
    #expect(readOnly.isComposerHiddenForReadOnly)
    #expect(readOnly.primaryAction == .none)
    #expect(!readOnly.showPlusButton)
    #expect(!readOnly.showMicButton)
    #expect(!readOnly.showInlineMic)
}
