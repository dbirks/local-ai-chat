import Foundation
import SwiftUI
import LACModels
import LAFeatureState

/// Calm empty state shown before the first message in a conversation.
@MainActor
public struct EmptyHomeView: View {
    public let coordinator: AppCoordinator

    public init(coordinator: AppCoordinator) {
        self.coordinator = coordinator
    }

    @Environment(\.colorScheme) private var colorScheme

    private var chat: ChatSessionStore { coordinator.chatSessionStore }
    private var theme: ThemeColors { ThemeColors.resolved(for: colorScheme) }

    private var greeting: String {
        let hour = Calendar.current.component(.hour, from: Date())
        if hour < 12 { return "Good morning" }
        if hour < 18 { return "Good afternoon" }
        return "Good evening"
    }

    private var serverName: String {
        coordinator.serverProfile?.name
            ?? coordinator.modelsSettingsStore.serverProfile?.name
            ?? "server"
    }

    private var modelDisplayName: String {
        let selectedID = chat.selectedModelID
            ?? coordinator.preferences.modalityDefaults.chatModelID
            ?? coordinator.capabilitiesSnapshot.effectiveModelID(for: .chat)
        if let selectedID,
           let model = coordinator.models.chatModels.first(where: { $0.id == selectedID }) {
            return model.displayName
        }
        if let selectedID { return selectedID }
        if let firstModel = coordinator.models.chatModels.first {
            return firstModel.displayName
        }
        return "No model selected"
    }

    private var recentConversation: Conversation? {
        let candidates = chat.conversations.filter { !$0.isDeleted }
        let sorted = candidates.sorted { $0.updatedAt > $1.updatedAt }
        if let activeID = chat.activeConversation?.id,
           let other = sorted.first(where: { $0.id != activeID }) {
            return other
        }
        return sorted.first
    }

    public var body: some View {
        VStack(spacing: 14) {
            Spacer(minLength: 24)
            VStack(spacing: 14) {
                Text(greeting)
                    .font(.title.weight(.semibold))
                    .foregroundStyle(theme.textPrimary)
                    .multilineTextAlignment(.center)
                HStack(spacing: 8) {
                    Circle()
                        .fill(coordinator.capabilitiesSnapshot.hasChat ? theme.statusOK : theme.textTertiary)
                        .frame(width: 7, height: 7)
                    Text("\(serverName) · \(modelDisplayName)")
                        .font(Typography.caption)
                        .foregroundStyle(theme.textSecondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                }
            }
            .padding(.horizontal, 8)

            if let recentConversation {
                Spacer(minLength: 48)
                resumeCard(conversation: recentConversation)
            }
            Spacer(minLength: 24)
        }
        .padding(.horizontal, 32)
        .padding(.vertical, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.background)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("chat-empty-home")
    }

    @ViewBuilder
    private func resumeCard(conversation: Conversation) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Pick up where you left off")
                .font(Typography.caption)
                .foregroundStyle(theme.textTertiary)
                .padding(.leading, 4)
            Button {
                Task { @MainActor in await chat.selectConversation(conversation) }
            } label: {
                VStack(alignment: .leading, spacing: 8) {
                    Text(conversation.title)
                        .font(Typography.secondary.weight(.medium))
                        .foregroundStyle(theme.textPrimary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text(resumeSubtitle(for: conversation))
                        .font(Typography.caption)
                        .foregroundStyle(theme.textSecondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .background(theme.groupedCard, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(theme.separator, lineWidth: 1)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Resume \(conversation.title)")
        }
    }

    private func resumeSubtitle(for conversation: Conversation) -> String {
        let sender = conversation.createdByName.isEmpty ? "Someone" : conversation.createdByName
        let space = conversation.isPrivate ? "Private" : "Family"
        return "\(sender) replied · \(space)"
    }
}
