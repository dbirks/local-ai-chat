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
    @State private var generatedImageData: Data?
    @State private var isGeneratedImageLoading = true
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
        .task(id: message.generatedImageAssetID) {
            await loadGeneratedImageData()
        }
    }

    // MARK: - User

    private var userMessage: some View {
        HStack {
            Spacer(minLength: 32)
            VStack(alignment: .trailing, spacing: 8) {
                if !message.attachments.isEmpty {
                    HStack(spacing: 8) {
                        ForEach(message.attachments) { attachment in
                            MessageAttachmentView(
                                attachment: attachment,
                                onTap: { onOpenImage?(message) }
                            )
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
        if message.generatedImageAssetID != nil || isStreamingImageMessage {
            GeneratedImageBubbleView(
                imageData: generatedImageData,
                isLoading: message.status == .streaming || isGeneratedImageLoading,
                revisedPrompt: message.revisedImagePrompt ?? message.content,
                onTapPreview: { onOpenImage?(message) }
            )
        }
    }

    private var isStreamingImageMessage: Bool {
        guard message.status == .streaming,
              message.generatedImageAssetID == nil else {
            return false
        }
        if coordinator.chatSessionStore.isImageMode { return true }
        guard let modelID = message.modelID else { return false }
        let snapshot = coordinator.capabilitiesSnapshot
        if snapshot.effectiveModelID(for: .imageGeneration) == modelID { return true }
        return snapshot.models.contains {
            $0.id == modelID && $0.effectiveCapabilities.contains(.imageGeneration)
        }
    }

    private func loadGeneratedImageData() async {
        generatedImageData = nil
        isGeneratedImageLoading = message.generatedImageAssetID != nil
        guard let assetID = message.generatedImageAssetID else { return }

        do {
            let store = try AssetStore()
            let data = try await store.loadAsset(assetID: assetID)
            guard !Task.isCancelled else { return }
            generatedImageData = data
        } catch {
            guard !Task.isCancelled else { return }
            generatedImageData = nil
        }
        isGeneratedImageLoading = false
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
    let onTap: (() -> Void)?

    @Environment(\.colorScheme) private var colorScheme

    init(attachment: MessageAttachment, onTap: (() -> Void)? = nil) {
        self.attachment = attachment
        self.onTap = onTap
    }

    private var theme: ThemeColors { ThemeColors.resolved(for: colorScheme) }

    var body: some View {
        if attachment.kind == .image {
            let image = LocalAssetImage(assetID: attachment.localAssetID)
                .frame(width: 72, height: 72)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(theme.separator, lineWidth: 1)
                }
            if let onTap {
                Button(action: onTap) { image }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Attachment: \(attachment.filename)")
                    .accessibilityHint("Open full-screen image viewer")
            } else {
                image.accessibilityLabel("Attachment: \(attachment.filename)")
            }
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
