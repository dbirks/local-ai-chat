import SwiftUI
import UIKit
import LACModels
import LAFeatureState

/// The native long-press actions for one chat message.
@MainActor
public struct MessageContextMenu: View {
    public let coordinator: AppCoordinator
    public let message: ChatMessage
    public let onReadAloud: ((ChatMessage) -> Void)?
    public let onSelectText: (() -> Void)?
    public let onDelete: (() -> Void)?

    public init(
        coordinator: AppCoordinator,
        message: ChatMessage,
        onReadAloud: ((ChatMessage) -> Void)? = nil,
        onSelectText: (() -> Void)? = nil,
        onDelete: (() -> Void)? = nil
    ) {
        self.coordinator = coordinator
        self.message = message
        self.onReadAloud = onReadAloud
        self.onSelectText = onSelectText
        self.onDelete = onDelete
    }

    private var chat: ChatSessionStore { coordinator.chatSessionStore }
    private var canMutate: Bool {
        !chat.isReadOnly && !chat.isStreaming && message.status != .streaming
    }
    private var hasSpeech: Bool {
        coordinator.capabilitiesSnapshot.hasSpeech && onReadAloud != nil
    }
    private var canRegenerate: Bool {
        guard canMutate, message.role == .assistant,
              let index = chat.messages.firstIndex(where: { $0.id == message.id }) else {
            return false
        }
        return chat.messages[..<index].contains { $0.role == .user }
    }
    private var otherModels: [ResolvedModel] {
        let models = coordinator.models.chatModels
        guard let currentID = message.modelID ?? chat.selectedModelID else {
            return models
        }
        return models.filter { $0.id != currentID }
    }
    private var showsModelMenu: Bool {
        canRegenerate && coordinator.models.chatModels.count > 1 && !otherModels.isEmpty
    }

    public var body: some View {
        Group {
            Button("Copy", systemImage: "doc.on.doc") {
                UIPasteboard.general.string = message.content
            }
            Button("Select text", systemImage: "text.alignleft") {
                onSelectText?()
            }
            if hasSpeech {
                Button("Read aloud", systemImage: "speaker.wave.1") {
                    onReadAloud?(message)
                }
            }
            ShareLink(item: message.content) {
                Label("Share", systemImage: "square.and.arrow.up")
            }
        }

        if canMutate {
            Divider()
            Group {
                if canRegenerate {
                    Button("Regenerate", systemImage: "arrow.clockwise") {
                        Task { @MainActor in await chat.regenerate(messageID: message.id) }
                    }
                }
                if showsModelMenu {
                    Menu("Try another model") {
                        ForEach(otherModels) { model in
                            Button(model.displayName) {
                                Task { @MainActor in
                                    await chat.tryAnotherModel(
                                        messageID: message.id,
                                        modelID: model.id
                                    )
                                }
                            }
                        }
                    }
                }
                Button("Branch into new chat", systemImage: "arrow.triangle.branch") {
                    Task { @MainActor in await chat.branchIntoNewChat(fromMessageID: message.id) }
                }
            }
            Divider()
            Button("Delete", systemImage: "trash", role: .destructive) {
                if let onDelete {
                    onDelete()
                } else {
                    Task { @MainActor in await chat.deleteMessage(id: message.id) }
                }
            }
        }
    }
}
