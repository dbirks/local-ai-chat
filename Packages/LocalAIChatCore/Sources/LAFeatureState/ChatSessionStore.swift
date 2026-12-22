import Foundation
import LACModels
#if canImport(Observation)
import Observation
#endif

/// Observable chat state. Network deltas are deliberately kept in memory;
/// only the final assistant message is sent to `saveTerminalMessage`.
#if canImport(Observation)
@Observable
#endif
@MainActor
public final class ChatSessionStore {
    public var activeConversation: Conversation?
    public var conversations: [Conversation] = []
    public var messages: [ChatMessage] = []
    public var composerText = ""
    public var isComposerFocused = false
    public var isImageMode = false
    public var attachments: [MessageAttachment] = []
    public var streamingMessageID: UUID?
    public var streamingVisibleText = ""
    public var streamingReasoningText = ""
    public var streamingThinkingSeconds: Double = 0
    public var isUserScrolledUp = false
    public var selectedModelID: String?
    public var capabilities: ServerCapabilitiesSnapshot = ServerCapabilitiesSnapshot()
    public var isOffline = false
    public var isReadOnly = false
    public var errorMessage: String?

    private let persistence: any PersistenceServicing
    private let streaming: any ChatStreamingServicing
    private let titleGenerator: (any TitleGenerating)?

    private var streamTask: Task<Void, Never>?
    private var imageTask: Task<Void, Never>?
    private var isPreparingReply = false
    private var streamMessages: [UUID: ChatMessage] = [:]
    private var terminalizedMessageIDs: Set<UUID> = []
    private var reasoningStartedAt: Date?

    public init(
        persistence: any PersistenceServicing,
        streaming: any ChatStreamingServicing,
        titleGenerator: (any TitleGenerating)? = nil
    ) {
        self.persistence = persistence
        self.streaming = streaming
        self.titleGenerator = titleGenerator
    }

    public convenience init(
        persistence: any PersistenceServicing,
        streamingService: any ChatStreamingServicing,
        titleGenerator: (any TitleGenerating)? = nil
    ) {
        self.init(persistence: persistence, streaming: streamingService, titleGenerator: titleGenerator)
    }

    public var isStreaming: Bool { streamingMessageID != nil }
    public var showJumpToLatest: Bool { isUserScrolledUp && isStreaming }

    public var composerPresentation: ComposerPresentation {
        ComposerStateMachine.derive(
            input: ComposerInputState(
                text: composerText,
                attachments: attachments,
                isFocused: isComposerFocused,
                isImageMode: isImageMode
            ),
            capabilities: capabilities,
            isOffline: isOffline,
            isReadOnly: isReadOnly,
            isStreaming: isStreaming
        )
    }

    /// Compose and send a user message, then start the reply in a child task.
    /// The user message is persisted immediately; the assistant placeholder is
    /// never persisted while it is streaming.
    public func sendMessage() async {
        guard !isStreaming, !isReadOnly, let conversation = activeConversation else { return }
        let text = composerText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || !attachments.isEmpty else { return }
        let userMessage = ChatMessage(
            conversationID: conversation.id,
            role: .user,
            content: text,
            status: .sent,
            attachments: Array(attachments.prefix(ComposerStateMachine.maxAttachments))
        )
        let imageMode = isImageMode
        await startReply(
            conversation: conversation,
            userMessage: userMessage,
            modelID: preferredModelID(for: imageMode ? .imageGeneration : .chat),
            requestMessages: messages + [userMessage],
            persistUser: true,
            imageMode: imageMode
        )
    }

    /// Cancel the active request and perform the one allowed terminal write.
    /// Cancellation is represented as a failed message with `cancelled` reason.
    public func stopStreaming() async {
        guard let messageID = streamingMessageID else { return }
        streamTask?.cancel()
        imageTask?.cancel()
        await finalizeStream(
            messageID: messageID,
            status: .failed,
            failureReason: "cancelled"
        )
    }

    /// Re-run the user prompt that produced an assistant message.
    public func regenerate(messageID: UUID) async {
        await retryAssistant(messageID: messageID, modelID: nil)
    }

    /// Re-run a prompt with an explicitly selected model.
    public func tryAnotherModel(messageID: UUID, modelID: String) async {
        await retryAssistant(messageID: messageID, modelID: modelID)
    }

    /// Copy the conversation prefix through `fromMessageID` into a new chat.
    public func branchIntoNewChat(fromMessageID: UUID) async {
        guard !isStreaming, let conversation = activeConversation,
              let index = messages.firstIndex(where: { $0.id == fromMessageID }) else { return }
        let prefix = Array(messages[...index])
        let branched = Conversation(
            title: "New Chat",
            isPrivate: conversation.isPrivate,
            defaultModelID: conversation.defaultModelID ?? selectedModelID,
            createdAt: Date(),
            updatedAt: Date()
        )
        let copied = prefix.map { message in
            var copy = message
            copy.id = UUID()
            copy.conversationID = branched.id
            copy.status = message.status == .failed ? .failed : .sent
            copy.failureReason = message.status == .failed ? message.failureReason : nil
            return copy
        }
        do {
            try await persistence.saveConversation(branched)
            if !copied.isEmpty { try await persistence.saveMessages(copied) }
        } catch {
            errorMessage = error.localizedDescription
            return
        }
        conversations.append(branched)
        activeConversation = branched
        messages = copied
        resetComposer()
        clearStreamingPresentation()
    }

    /// Delete one message without affecting the rest of the conversation.
    public func deleteMessage(id: UUID) async {
        guard let index = messages.firstIndex(where: { $0.id == id }) else { return }
        if streamingMessageID == id { await stopStreaming() }
        do {
            try await persistence.deleteMessage(id: id)
            messages.remove(at: index)
            streamMessages.removeValue(forKey: id)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Create and select an empty conversation.
    public func startNewChat(isPrivate: Bool) async {
        if isStreaming { await stopStreaming() }
        let conversation = Conversation(
            isPrivate: isPrivate,
            defaultModelID: selectedModelID,
            createdAt: Date(),
            updatedAt: Date()
        )
        do {
            try await persistence.saveConversation(conversation)
        } catch {
            errorMessage = error.localizedDescription
            return
        }
        conversations.append(conversation)
        activeConversation = conversation
        messages = []
        resetComposer()
        clearStreamingPresentation()
    }

    /// Load a conversation and its messages from persistence.
    public func selectConversation(_ conversation: Conversation) async {
        if isStreaming { await stopStreaming() }
        var selected = conversation
        if let index = conversations.firstIndex(where: { $0.id == selected.id }) {
            selected = conversations[index]
        } else {
            conversations.append(selected)
        }
        activeConversation = selected
        do {
            messages = try await persistence.loadMessages(conversationID: selected.id)
            messages.sort { $0.createdAt < $1.createdAt }
        } catch {
            messages = []
            errorMessage = error.localizedDescription
        }
        resetComposer()
        clearStreamingPresentation()
    }

    /// UUID convenience for sidebar/navigation callers.
    public func selectConversation(_ id: UUID) async {
        guard let conversation = conversations.first(where: { $0.id == id }) else { return }
        await selectConversation(conversation)
    }

    /// Wait for the current child task. This is useful for deterministic tests
    /// and for callers that need to know when the terminal write has finished.
    public func waitForStreaming() async {
        while isStreaming {
            if let task = streamTask {
                await task.value
            } else if let task = imageTask {
                await task.value
            } else {
                break
            }
        }
    }

    public func updateScrollPosition(isScrolledUp: Bool) {
        isUserScrolledUp = isScrolledUp
    }

    public func scrollToLatest() {
        isUserScrolledUp = false
    }

    private func preferredModelID(for modality: FeatureModality) -> String {
        if let selectedModelID { return selectedModelID }
        if modality == .imageGeneration, let imageModelID = capabilities.effectiveModelID(for: .imageGeneration) {
            return imageModelID
        }
        if let defaultModelID = activeConversation?.defaultModelID { return defaultModelID }
        return capabilities.effectiveModelID(for: modality) ?? ""
    }

    private func startReply(
        conversation: Conversation,
        userMessage: ChatMessage?,
        modelID: String,
        requestMessages: [ChatMessage],
        persistUser: Bool,
        imageMode: Bool
    ) async {
        guard !isStreaming, !isPreparingReply else { return }
        isPreparingReply = true
        defer { isPreparingReply = false }
        var updatedConversation = conversation
        updatedConversation.updatedAt = Date()
        do {
            try await persistence.saveConversation(updatedConversation)
            if persistUser, let userMessage {
                try await persistence.saveMessages([userMessage])
            }
        } catch {
            errorMessage = error.localizedDescription
            return
        }

        activeConversation = updatedConversation
        if let index = conversations.firstIndex(where: { $0.id == updatedConversation.id }) {
            conversations[index] = updatedConversation
        } else {
            conversations.append(updatedConversation)
        }
        if let userMessage { messages.append(userMessage) }

        let reply = ChatMessage(
            conversationID: updatedConversation.id,
            role: .assistant,
            modelID: modelID.isEmpty ? nil : modelID,
            status: .streaming
        )
        streamMessages[reply.id] = reply
        messages.append(reply)
        streamingMessageID = reply.id
        streamingVisibleText = ""
        streamingReasoningText = ""
        streamingThinkingSeconds = 0
        reasoningStartedAt = nil
        if userMessage != nil {
            composerText = ""
            attachments = []
            isImageMode = false
            isComposerFocused = false
            isUserScrolledUp = false
        }

        if imageMode {
            let prompt = userMessage?.content
                ?? messages.last(where: { $0.role == .user })?.content
                ?? ""
            startImageGeneration(prompt: prompt, messageID: reply.id, modelID: modelID)
        } else {
            let stream = streaming.streamReply(
                conversationID: updatedConversation.id,
                messages: requestMessages,
                modelID: modelID
            )
            streamTask = Task { @MainActor [weak self] in
                guard let self else { return }
                await self.consumeStream(
                    stream,
                    messageID: reply.id,
                    conversationID: updatedConversation.id
                )
            }
        }
    }

    private func consumeStream(
        _ stream: AsyncThrowingStream<ChatStreamChunk, Error>,
        messageID: UUID,
        conversationID: UUID
    ) async {
        do {
            for try await chunk in stream {
                if Task.isCancelled { break }
                switch chunk {
                case let .reasoningDelta(delta):
                    if streamingReasoningText.isEmpty { reasoningStartedAt = Date() }
                    if let startedAt = reasoningStartedAt {
                        streamingThinkingSeconds = Date().timeIntervalSince(startedAt)
                    }
                    streamingReasoningText += delta
                case let .contentDelta(delta):
                    if !streamingReasoningText.isEmpty, let startedAt = reasoningStartedAt {
                        streamingThinkingSeconds = Date().timeIntervalSince(startedAt)
                    }
                    streamingVisibleText += delta
                }
                updateStreamingMessage(messageID: messageID, conversationID: conversationID)
            }
            if Task.isCancelled {
                await finalizeStream(messageID: messageID, status: .failed, failureReason: "cancelled")
            } else {
                await finalizeStream(messageID: messageID, status: .sent)
            }
        } catch {
            if Task.isCancelled {
                await finalizeStream(messageID: messageID, status: .failed, failureReason: "cancelled")
            } else {
                await finalizeStream(messageID: messageID, status: .failed, failureReason: error.localizedDescription)
            }
        }
    }

    private func startImageGeneration(prompt: String, messageID: UUID, modelID: String) {
        imageTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let payload = try await self.streaming.generateImage(prompt: prompt, modelID: modelID)
                if Task.isCancelled {
                    await self.finalizeStream(messageID: messageID, status: .failed, failureReason: "cancelled")
                } else {
                    await self.finalizeStream(
                        messageID: messageID,
                        status: .sent,
                        generatedImageAssetID: payload.localAssetID,
                        revisedImagePrompt: payload.revisedPrompt
                    )
                }
            } catch {
                await self.finalizeStream(
                    messageID: messageID,
                    status: .failed,
                    failureReason: Task.isCancelled ? "cancelled" : error.localizedDescription
                )
            }
        }
    }

    private func updateStreamingMessage(messageID: UUID, conversationID: UUID) {
        guard streamingMessageID == messageID,
              var message = streamMessages[messageID] else { return }
        message.content = streamingVisibleText
        message.reasoningContent = streamingReasoningText.isEmpty ? nil : streamingReasoningText
        message.reasoningDurationSeconds = streamingThinkingSeconds
        message.status = .streaming
        streamMessages[messageID] = message
        if activeConversation?.id == conversationID, let index = messages.firstIndex(where: { $0.id == messageID }) {
            messages[index] = message
        }
    }

    private func finalizeStream(
        messageID: UUID,
        status: MessageStatus,
        failureReason: String? = nil,
        generatedImageAssetID: String? = nil,
        revisedImagePrompt: String? = nil
    ) async {
        guard terminalizedMessageIDs.insert(messageID).inserted else { return }
        guard var message = streamMessages.removeValue(forKey: messageID) else { return }
        let isCurrentStream = streamingMessageID == messageID
        if isCurrentStream {
            message.content = streamingVisibleText
            message.reasoningContent = streamingReasoningText.isEmpty ? nil : streamingReasoningText
            if let reasoning = message.reasoningContent, !reasoning.isEmpty, let startedAt = reasoningStartedAt {
                message.reasoningDurationSeconds = Date().timeIntervalSince(startedAt)
            } else {
                message.reasoningDurationSeconds = streamingThinkingSeconds
            }
        }
        message.status = status
        message.failureReason = failureReason
        message.generatedImageAssetID = generatedImageAssetID
        message.revisedImagePrompt = revisedImagePrompt
        if generatedImageAssetID != nil, var conversation = activeConversation,
           conversation.id == message.conversationID {
            conversation.hasGeneratedImages = true
            activeConversation = conversation
            if let index = conversations.firstIndex(where: { $0.id == conversation.id }) {
                conversations[index] = conversation
            }
        }
        if activeConversation?.id == message.conversationID,
           isCurrentStream || messages.contains(where: { $0.id == messageID }) {
            if let index = messages.firstIndex(where: { $0.id == messageID }) {
                messages[index] = message
            } else {
                messages.append(message)
            }
        }
        do {
            try await persistence.saveTerminalMessage(message)
        } catch {
            errorMessage = error.localizedDescription
        }
        if status == .sent { await maybeGenerateTitle(for: message) }
        if streamingMessageID == messageID { clearStreamingPresentation() }
    }

    private func maybeGenerateTitle(for message: ChatMessage) async {
        guard let titleGenerator,
              var conversation = activeConversation,
              conversation.id == message.conversationID,
              streamingMessageID == message.id,
              conversation.title == "New Chat",
              let firstUser = messages.first(where: { $0.role == .user }),
              !message.content.isEmpty else { return }
        let title = await titleGenerator.generateTitle(
            firstPrompt: firstUser.content,
            firstReply: message.content
        )
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              activeConversation?.id == conversation.id else { return }
        conversation.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        conversation.updatedAt = Date()
        activeConversation = conversation
        if let index = conversations.firstIndex(where: { $0.id == conversation.id }) {
            conversations[index] = conversation
        }
        try? await persistence.saveConversation(conversation)
    }

    private func retryAssistant(messageID: UUID, modelID: String?) async {
        guard !isStreaming, !isReadOnly, let conversation = activeConversation,
              let index = messages.firstIndex(where: { $0.id == messageID }),
              messages[index].role == .assistant,
              messages[..<index].contains(where: { $0.role == .user }) else { return }
        let oldMessage = messages[index]
        let requestMessages = Array(messages[..<index])
        messages.remove(at: index)
        do {
            try await persistence.deleteMessage(id: oldMessage.id)
        } catch {
            messages.insert(oldMessage, at: index)
            errorMessage = error.localizedDescription
            return
        }
        await startReply(
            conversation: conversation,
            userMessage: nil,
            modelID: modelID ?? selectedModelID ?? oldMessage.modelID ?? "",
            requestMessages: requestMessages,
            persistUser: false,
            imageMode: false
        )
    }

    private func resetComposer() {
        composerText = ""
        attachments = []
        isImageMode = false
        isComposerFocused = false
    }

    private func clearStreamingPresentation() {
        streamingMessageID = nil
        streamingVisibleText = ""
        streamingReasoningText = ""
        streamingThinkingSeconds = 0
        reasoningStartedAt = nil
        streamTask = nil
        imageTask = nil
    }
}
