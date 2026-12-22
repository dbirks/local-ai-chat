import Foundation
import SwiftUI
import UIKit
import LACModels
import LAFeatureState
import LAPersistence

/// One user, assistant, or system message in the conversation timeline.
@MainActor
public struct MessageRowView: View {
    public let coordinator: AppCoordinator
    public let message: ChatMessage
    public let onReadAloud: ((ChatMessage) -> Void)?
    public let onOpenImage: ((ChatMessage) -> Void)?

    @State private var showsSelectableText = false
    @State private var showsDeleteConfirmation = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    public init(
        coordinator: AppCoordinator,
        message: ChatMessage,
        onReadAloud: ((ChatMessage) -> Void)? = nil,
        onOpenImage: ((ChatMessage) -> Void)? = nil
    ) {
        self.coordinator = coordinator
        self.message = message
        self.onReadAloud = onReadAloud
        self.onOpenImage = onOpenImage
    }

    private var chat: ChatSessionStore { coordinator.chatSessionStore }
    private var theme: ThemeColors { ThemeColors.resolved(for: colorScheme) }
    private var hasSpeech: Bool { coordinator.capabilitiesSnapshot.hasSpeech }
    private var userBubbleMaxWidth: CGFloat {
        horizontalSizeClass == .regular ? 460 : 280
    }

    public var body: some View {
        Group {
            if message.role == .user {
                userMessage
            } else if message.role == .assistant {
                assistantMessage
            } else {
                systemMessage
            }
        }
        .frame(maxWidth: .infinity)
        .contextMenu {
            MessageContextMenu(
                coordinator: coordinator,
                message: message,
                onReadAloud: onReadAloud,
                onSelectText: { showsSelectableText = true },
                onDelete: { showsDeleteConfirmation = true }
            )
        }
        .sheet(isPresented: $showsSelectableText) {
            selectableTextSheet
        }
        .alert("Delete message?", isPresented: $showsDeleteConfirmation) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) {
                Task { @MainActor in await chat.deleteMessage(id: message.id) }
            }
        } message: {
            Text("This message will be removed from the conversation.")
        }
        .accessibilityIdentifier("message-row")
    }

    // MARK: - User

    private var userMessage: some View {
        HStack {
            Spacer(minLength: 32)
            VStack(alignment: .trailing, spacing: 8) {
                if !message.attachments.isEmpty {
                    HStack(spacing: 8) {
                        ForEach(message.attachments) { attachment in
                            MessageAttachmentView(attachment: attachment)
                        }
                    }
                }
                if !message.content.isEmpty {
                    Text(message.content)
                        .font(Typography.body)
                        .foregroundStyle(theme.textPrimary)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(
                            theme.raisedFill,
                            in: RoundedRectangle(cornerRadius: 22, style: .continuous)
                        )
                        .frame(maxWidth: userBubbleMaxWidth, alignment: .trailing)
                }
                if message.status == .queued {
                    Label(
                        "Sends when \(serverName) is back",
                        systemImage: "clock"
                    )
                    .font(Typography.caption)
                    .foregroundStyle(theme.textSecondary)
                    .multilineTextAlignment(.trailing)
                }
                if let failureReason = message.failureReason, message.status == .failed {
                    Text(failureReason)
                        .font(Typography.caption)
                        .foregroundStyle(theme.textSecondary)
                        .multilineTextAlignment(.trailing)
                }
            }
            .frame(
                maxWidth: message.attachments.isEmpty ? userBubbleMaxWidth : 360,
                alignment: .trailing
            )
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Assistant

    @ViewBuilder
    private var assistantMessage: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let reasoning = message.reasoningContent, !reasoning.isEmpty {
                ReasoningBlockView(message: message)
            }
            if !message.content.isEmpty || message.status == .streaming {
                MessageBodyView(message: message)
            }
            generatedImage
            if let failureReason = message.failureReason, message.status == .failed {
                Text(failureReason)
                    .font(Typography.caption)
                    .foregroundStyle(theme.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 8) {
                ModelIconTile(
                    icon: attributedModel?.icon ?? .robot,
                    color: attributedModel?.color ?? .gray,
                    size: 18
                )
                Text(attribution)
                    .font(Typography.caption)
                    .foregroundStyle(theme.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 8)
                if hasSpeech, let onReadAloud {
                    Button { onReadAloud(message) } label: {
                        Label("Listen", systemImage: "speaker.wave.2")
                    }
                    .font(Typography.caption.weight(.semibold))
                    .foregroundStyle(theme.textSecondary)
                    .frame(minWidth: GlassTokens.minimumTouchTarget, minHeight: GlassTokens.minimumTouchTarget)
                    .accessibilityLabel("Read aloud")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var generatedImage: some View {
        if let assetID = message.generatedImageAssetID {
            let image = LocalAssetImage(assetID: assetID)
                .frame(maxWidth: .infinity)
                .frame(height: 220)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(theme.separator, lineWidth: 1)
                }
            if let onOpenImage {
                Button { onOpenImage(message) } label: {
                    image
                        .overlay(alignment: .bottomTrailing) {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .font(.caption)
                                .foregroundStyle(theme.textPrimary)
                                .padding(10)
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open generated image")
            } else {
                image
            }
        }
    }

    // MARK: - System and sheets

    private var systemMessage: some View {
        MessageBodyView(message: message)
            .padding(.vertical, 4)
    }

    private var selectableTextSheet: some View {
        NavigationStack {
            ScrollView {
                MessageBodyView(message: message)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
            }
            .background(theme.background)
            .navigationTitle("Message")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                Button("Done") { showsSelectableText = false }
            }
        }
    }

    // MARK: - Presentation values

    private var serverName: String {
        coordinator.serverProfile?.name
            ?? coordinator.modelsSettingsStore.serverProfile?.name
            ?? "server"
    }

    private var attributedModel: ResolvedModel? {
        guard let modelID = message.modelID else { return nil }
        return coordinator.models.chatModels.first { $0.id == modelID }
            ?? coordinator.capabilitiesSnapshot.models.first { $0.id == modelID }
    }

    private var attribution: String {
        let name = attributedModel?.displayName ?? message.modelID ?? "Assistant"
        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return "\(name) · \(formatter.string(from: message.createdAt))"
    }
}

@MainActor
private struct MessageAttachmentView: View {
    let attachment: MessageAttachment
    @Environment(\.colorScheme) private var colorScheme

    private var theme: ThemeColors { ThemeColors.resolved(for: colorScheme) }

    var body: some View {
        if attachment.kind == .image {
            LocalAssetImage(assetID: attachment.localAssetID)
                .frame(width: 72, height: 72)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(theme.separator, lineWidth: 1)
                }
                .accessibilityLabel("Attachment: \(attachment.filename)")
        } else {
            HStack(spacing: 6) {
                Image(systemName: attachment.kind == .pdf ? "doc.fill" : "doc")
                Text(attachment.filename)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .font(Typography.caption)
            .foregroundStyle(theme.textSecondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(theme.raisedFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .accessibilityLabel("Attachment: \(attachment.filename)")
        }
    }
}

@MainActor
private struct LocalAssetImage: View {
    let assetID: String
    @State private var image: UIImage?
    @Environment(\.colorScheme) private var colorScheme

    private var theme: ThemeColors { ThemeColors.resolved(for: colorScheme) }

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Rectangle()
                    .fill(theme.imageCard)
                    .overlay {
                        Image(systemName: "photo")
                            .font(.title2)
                            .foregroundStyle(theme.textTertiary)
                    }
            }
        }
        .task(id: assetID) {
            image = nil
            do {
                let store = try AssetStore()
                let data = try await store.loadAsset(assetID: assetID)
                image = UIImage(data: data)
            } catch {
                image = nil
            }
        }
    }
}
