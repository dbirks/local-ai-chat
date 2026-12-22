import SwiftUI
import LACModels
import LAFeatureState

/// The shared conversation navigation used by the iPhone drawer and the iPad
/// split-view sidebar. All state lives in the coordinator; this view only
/// presents it and forwards navigation requests to the root container.
@MainActor
public struct SidebarContentView: View {
    private let coordinator: AppCoordinator
    private let onNewChat: () -> Void
    private let onOpenFamily: () -> Void
    private let onOpenSettings: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    public init(
        coordinator: AppCoordinator,
        onNewChat: @escaping () -> Void = {},
        onOpenFamily: @escaping () -> Void = {},
        onOpenSettings: @escaping () -> Void = {}
    ) {
        self.coordinator = coordinator
        self.onNewChat = onNewChat
        self.onOpenFamily = onOpenFamily
        self.onOpenSettings = onOpenSettings
    }

    private var theme: ThemeColors { ThemeColors.resolved(for: colorScheme) }
    private var sidebar: SidebarStore { coordinator.sidebarStore }
    private var groups: [ConversationGroup] { sidebar.groupedConversations.groups }

    public var body: some View {
        VStack(spacing: 0) {
            header
            conversationList
            footer
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .background(theme.sidebarBackground)
        .accessibilityIdentifier("sidebar-content")
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Chats")
    }

    private var header: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.callout)
                        .foregroundStyle(theme.textSecondary)
                        .accessibilityHidden(true)
                    TextField("Search chats", text: searchBinding)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .foregroundStyle(theme.textPrimary)
                        .tint(theme.textPrimary)
                        .accessibilityLabel("Search chats")
                        .accessibilityIdentifier("sidebar-search-field")
                }
                .padding(.horizontal, 12)
                .frame(minHeight: 40)
                .background(theme.searchField, in: Capsule())

                Button(action: onNewChat) {
                    Image(systemName: "square.and.pencil")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(theme.textPrimary)
                        .frame(width: 40, height: 40)
                        .background(theme.searchField, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .frame(width: GlassTokens.minimumTouchTarget, height: GlassTokens.minimumTouchTarget)
                .accessibilityLabel("New chat")
                .accessibilityHint("Starts a new chat")
                .accessibilityIdentifier("sidebar-new-chat-button")
            }

            Button(action: onOpenFamily) {
                HStack(spacing: 10) {
                    overlappingAvatars
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Family library")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(theme.textPrimary)
                        Text(familySubtitle)
                            .font(.caption)
                            .foregroundStyle(theme.textSecondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(theme.textSecondary)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, 12)
                .frame(minHeight: 54)
                .background(theme.groupedCard, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
            .padding(.top, 12)
            .accessibilityIdentifier("family-library-button")

            filterControl
                .padding(.top, 12)
        }
        .padding(.bottom, 8)
    }

    private var overlappingAvatars: some View {
        HStack(spacing: -9) {
            ForEach(Array(familyMembers.prefix(3))) { member in
                AvatarBadgeView(
                    initials: member.initials,
                    colorIndex: member.colorIndex,
                    isOwner: member.isOwner,
                    size: 26
                )
                .overlay {
                    Circle()
                        .stroke(theme.groupedCard, lineWidth: 2)
                }
            }
        }
        .frame(minWidth: 26)
    }

    private var filterControl: some View {
        HStack(spacing: 2) {
            ForEach(0..<filterItems.count, id: \.self) { index in
                let item = filterItems[index]
                let selected = sidebar.filter == item.0
                let traits: AccessibilityTraits = selected ? .isSelected : []
                Button(action: { sidebar.filter = item.0 }) {
                    Text(item.1)
                        .font(.footnote.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 30)
                        .foregroundStyle(selected ? theme.textPrimary : theme.textSecondary)
                        .background(
                            selected ? theme.segmentedSelected : Color.clear,
                            in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.1)
                .accessibilityAddTraits(traits)
                .accessibilityIdentifier("sidebar-filter-\(item.0.rawValue)")
            }
        }
        .padding(2)
        .background(theme.segmentedTrack, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Show chats from")
    }

    private var conversationList: some View {
        List {
            if groups.isEmpty {
                Text("No chats found")
                    .font(.callout)
                    .foregroundStyle(theme.textSecondary)
                    .frame(maxWidth: .infinity, minHeight: 88)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
            } else {
                ForEach(groups) { group in
                    Section(
                        header: Text(group.title)
                            .font(.caption)
                            .foregroundStyle(theme.textSecondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 10)
                            .padding(.top, 12)
                            .padding(.bottom, 2)
                    ) {
                        ForEach(group.conversations) { conversation in
                            conversationRow(conversation)
                                .listRowInsets(EdgeInsets())
                                .listRowBackground(Color.clear)
                                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                    Button(role: .destructive, action: { delete(conversation) }) {
                                        Label("Delete", systemImage: "trash")
                                    }
                                    .accessibilityLabel("Delete \(conversation.title)")
                                }
                        }
                    }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .environment(\.defaultMinListRowHeight, 44)
        .accessibilityIdentifier("sidebar-conversation-list")
    }

    private func conversationRow(_ conversation: Conversation) -> some View {
        let selected = coordinator.chatSessionStore.activeConversation?.id == conversation.id
        return Button(action: { select(conversation) }) {
            HStack(spacing: 10) {
                AvatarBadgeView(
                    initials: initials(from: conversation.createdByName),
                    colorIndex: conversation.createdByColorIndex,
                    isOwner: isOwner(conversation),
                    size: 22
                )
                HStack(spacing: 4) {
                    Text(conversation.title)
                        .font(.callout)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .foregroundStyle(theme.textPrimary)
                    if conversation.isPrivate {
                        Image(systemName: "lock.fill")
                            .font(.caption2)
                            .foregroundStyle(theme.textSecondary)
                            .accessibilityLabel("Private chat")
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .background(
                selected ? theme.raisedFillAlpha : Color.clear,
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("conversation-\(conversation.id.uuidString)")
    }

    private var footer: some View {
        VStack(spacing: 4) {
            Divider()
                .overlay(theme.separator)
            Button(action: onOpenSettings) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(isConnected ? theme.statusOK : theme.statusWarning)
                        .frame(width: 8, height: 8)
                        .accessibilityHidden(true)
                    Text(serverName)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(theme.textPrimary)
                    Text("· \(connectionStatus)")
                        .font(.caption)
                        .foregroundStyle(theme.textSecondary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(serverName), \(connectionStatus)")

            HStack(spacing: 10) {
                AvatarBadgeView(
                    initials: initials(from: accountName),
                    colorIndex: 0,
                    isOwner: true,
                    size: 30
                )
                VStack(alignment: .leading, spacing: 1) {
                    Text(accountName)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(theme.textPrimary)
                        .lineLimit(1)
                    Text(accountSubtitle)
                        .font(.caption2)
                        .foregroundStyle(theme.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Button(action: onOpenSettings) {
                    Image(systemName: "gearshape")
                        .font(.callout)
                        .foregroundStyle(theme.textSecondary)
                        .frame(width: 36, height: 36)
                        .background(theme.raisedFill, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .frame(width: GlassTokens.minimumTouchTarget, height: GlassTokens.minimumTouchTarget)
                .accessibilityLabel("Settings")
                .accessibilityIdentifier("open-settings-button")
            }
        }
        .padding(.top, 8)
        .padding(.bottom, 4)
    }

    private var searchBinding: Binding<String> {
        Binding(
            get: { sidebar.searchQuery },
            set: { sidebar.searchQuery = $0 }
        )
    }

    private let filterItems: [(SidebarFilter, String)] = [
        (.everyone, "Everyone"),
        (.mine, "Mine"),
        (.images, "Images")
    ]

    private var familyMembers: [FamilyMember] {
        switch coordinator.familyStore.state {
        case .owner(_, let members, _, _):
            return Array(members.prefix(3))
        case .participant(let ownerName, _, _, _):
            return [FamilyMember(id: "owner", displayName: ownerName, isOwner: true)]
        case .notShared:
            return [FamilyMember(id: "current-user", displayName: accountName, isOwner: true)]
        }
    }

    private var familySubtitle: String {
        switch coordinator.familyStore.state {
        case .owner:
            return "Everyone sees every chat"
        case .participant(let ownerName, _, _, _):
            return "Shared by \(ownerName)"
        case .notShared:
            return "Your chats stay private"
        }
    }

    private var accountName: String {
        if case .owner(_, let members, _, _) = coordinator.familyStore.state,
           let owner = members.first(where: { $0.isOwner }) {
            return owner.displayName
        }
        if let active = coordinator.chatSessionStore.activeConversation,
           active.createdByParticipantID == sidebar.currentParticipantID {
            return active.createdByName
        }
        return "You"
    }

    private var accountSubtitle: String {
        if case .participant = coordinator.familyStore.state {
            return "Family member · iCloud"
        }
        return "Library owner · iCloud"
    }

    private var serverName: String { coordinator.serverProfile?.name ?? "Server" }

    private var isConnected: Bool {
        guard !coordinator.chatSessionStore.isOffline else { return false }
        if case .connected = coordinator.connectionState { return true }
        return false
    }

    private var connectionStatus: String {
        if coordinator.chatSessionStore.isOffline { return "Offline" }
        switch coordinator.connectionState {
        case .connected:
            let count = coordinator.modelsSettingsStore.resolvedModels.filter { !$0.isHidden }.count
            return count == 1 ? "Connected · 1 model" : "Connected · \(count) models"
        case .retrying:
            return "Reconnecting…"
        case .unreachable:
            return "Unreachable"
        }
    }

    private func select(_ conversation: Conversation) {
        sidebar.isDrawerOpen = false
        Task { @MainActor in
            await coordinator.chatSessionStore.selectConversation(conversation)
        }
    }

    private func delete(_ conversation: Conversation) {
        Task { @MainActor in
            let isActive = coordinator.chatSessionStore.activeConversation?.id == conversation.id
            if isActive, coordinator.chatSessionStore.isStreaming {
                await coordinator.chatSessionStore.stopStreaming()
            }
            sidebar.removeConversation(id: conversation.id)
            coordinator.chatSessionStore.conversations.removeAll { $0.id == conversation.id }
            if coordinator.chatSessionStore.activeConversation?.id == conversation.id {
                coordinator.chatSessionStore.activeConversation = nil
                coordinator.chatSessionStore.messages = []
                coordinator.chatSessionStore.composerText = ""
                coordinator.chatSessionStore.attachments = []
                coordinator.chatSessionStore.isImageMode = false
                coordinator.chatSessionStore.isComposerFocused = false
            }
        }
    }

    private func isOwner(_ conversation: Conversation) -> Bool {
        if let participantID = sidebar.currentParticipantID {
            return conversation.createdByParticipantID == participantID
        }
        return conversation.createdByParticipantID == nil
    }

    private func initials(from name: String) -> String {
        let words = name.split(whereSeparator: { $0.isWhitespace })
        guard !words.isEmpty else { return "?" }
        return words.prefix(2).map { String($0.prefix(1)) }.joined()
    }
}
