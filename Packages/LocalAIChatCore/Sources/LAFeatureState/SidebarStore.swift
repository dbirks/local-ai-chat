import Foundation
import LACModels
#if canImport(Observation)
import Observation
#endif

public enum SidebarFilter: String, Sendable, Equatable {
    case everyone
    case mine
    case images
}

/// One dated section in the sidebar. The title is stable for SwiftUI section
/// headers and accessibility labels.
public struct ConversationGroup: Sendable, Equatable, Identifiable {
    public let title: String
    public let conversations: [Conversation]
    public var id: String { title }
    public var key: String { title }
    public var items: [Conversation] { conversations }

    public init(title: String, conversations: [Conversation]) {
        self.title = title
        self.conversations = conversations
    }
}

/// A small ordered collection that also supports lookup by section title.
/// It keeps group order deterministic while allowing `groups["Today"]` style
/// lookups in state tests and non-SwiftUI callers.
public struct ConversationGroups: Sendable, Equatable, RandomAccessCollection {
    public private(set) var groups: [ConversationGroup]

    public init(_ groups: [ConversationGroup] = []) {
        self.groups = groups
    }

    public var count: Int { groups.count }
    public var isEmpty: Bool { groups.isEmpty }
    public var startIndex: Int { groups.startIndex }
    public var endIndex: Int { groups.endIndex }
    public var titles: [String] { groups.map(\.title) }
    public var keys: [String] { titles }
    public var values: [[Conversation]] { groups.map(\.conversations) }
    public var dictionary: [String: [Conversation]] {
        groups.reduce(into: [String: [Conversation]]()) { result, group in
            result[group.title] = group.conversations
        }
    }

    public subscript(index: Int) -> ConversationGroup { groups[index] }
    public subscript(title: String) -> [Conversation]? {
        groups.first(where: { $0.title == title })?.conversations
    }

    public func index(after index: Int) -> Int { groups.index(after: index) }
    public func index(before index: Int) -> Int { groups.index(before: index) }
    public func index(_ index: Int, offsetBy offset: Int) -> Int {
        groups.index(index, offsetBy: offset)
    }
    public func index(_ index: Int, offsetBy offset: Int, limitedBy limit: Int) -> Int? {
        groups.index(index, offsetBy: offset, limitedBy: limit)
    }

    public static func == (lhs: ConversationGroups, rhs: [String: [Conversation]]) -> Bool {
        lhs.dictionary == rhs
    }

    public static func == (lhs: [String: [Conversation]], rhs: ConversationGroups) -> Bool {
        lhs == rhs.dictionary
    }
}

/// Filtering, search, and activity-date grouping for the conversation drawer.
#if canImport(Observation)
@Observable
#endif
@MainActor
public final class SidebarStore {
    public typealias Filter = SidebarFilter

    public var filter: SidebarFilter = .everyone
    public var searchQuery = ""
    public var conversations: [Conversation] = []
    public var messagesByConversation: [UUID: [ChatMessage]] = [:]
    public var imageConversationIDs: Set<UUID> = []
    public var currentParticipantID: String?
    public var isDrawerOpen = false
    public var referenceDate: Date = Date()
    public var calendar: Calendar = .current

    public init(
        conversations: [Conversation] = [],
        currentParticipantID: String? = nil
    ) {
        self.conversations = conversations
        self.currentParticipantID = currentParticipantID
    }

    public var allConversations: [Conversation] {
        get { conversations }
        set { conversations = newValue }
    }

    public var groupedConversations: ConversationGroups {
        let visible = filteredConversations
        var buckets: [String: [Conversation]] = [
            "Today": [],
            "Yesterday": [],
            "Previous 7 Days": [],
            "Older": []
        ]
        for conversation in visible {
            buckets[section(for: conversation.updatedAt)]?.append(conversation)
        }
        let order = ["Today", "Yesterday", "Previous 7 Days", "Older"]
        let groups = order.compactMap { title -> ConversationGroup? in
            guard let items = buckets[title], !items.isEmpty else { return nil }
            return ConversationGroup(
                title: title,
                conversations: items.sorted { lhs, rhs in
                    if lhs.updatedAt == rhs.updatedAt { return lhs.id.uuidString < rhs.id.uuidString }
                    return lhs.updatedAt > rhs.updatedAt
                }
            )
        }
        return ConversationGroups(groups)
    }

    /// Array form convenient for `ForEach` and section headers.
    public var orderedGroups: [ConversationGroup] { groupedConversations.groups }
    public var groupedConversationMap: [String: [Conversation]] {
        groupedConversations.dictionary
    }

    public func upsertConversation(_ conversation: Conversation) {
        if let index = conversations.firstIndex(where: { $0.id == conversation.id }) {
            conversations[index] = conversation
        } else {
            conversations.append(conversation)
        }
    }

    public func removeConversation(id: UUID) {
        conversations.removeAll { $0.id == id }
        messagesByConversation.removeValue(forKey: id)
        imageConversationIDs.remove(id)
    }

    private var filteredConversations: [Conversation] {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        return conversations.filter { conversation in
            guard !conversation.isDeleted else { return false }
            switch filter {
            case .everyone:
                break
            case .mine:
                if let currentParticipantID {
                    if conversation.createdByParticipantID != currentParticipantID { return false }
                } else if conversation.createdByParticipantID != nil {
                    return false
                }
            case .images:
                guard hasImages(conversation) else { return false }
            }
            if !query.isEmpty,
               !conversation.title.localizedCaseInsensitiveContains(query) { return false }
            return true
        }
    }

    private func hasImages(_ conversation: Conversation) -> Bool {
        if conversation.hasGeneratedImages || imageConversationIDs.contains(conversation.id) {
            return true
        }
        guard let messages = messagesByConversation[conversation.id] else { return false }
        return messages.contains { message in
            message.generatedImageAssetID != nil
                || message.attachments.contains { $0.kind == .image }
        }
    }

    private func section(for date: Date) -> String {
        let today = calendar.startOfDay(for: referenceDate)
        let activityDay = calendar.startOfDay(for: date)
        let components = calendar.dateComponents([.day], from: activityDay, to: today)
        let days = max(0, components.day ?? 0)
        if days == 0 { return "Today" }
        if days == 1 { return "Yesterday" }
        if days <= 7 { return "Previous 7 Days" }
        return "Older"
    }
}
