import Foundation
import LACModels

/// One queued message reference handed to the sender during a drain.
public struct QueuedMessage: Sendable, Equatable, Hashable, Identifiable {
    public var id: UUID { messageID }
    public let conversationID: UUID
    public let messageID: UUID

    public init(conversationID: UUID, messageID: UUID) {
        self.conversationID = conversationID
        self.messageID = messageID
    }
}

/// Ordered FIFO offline outbox for messages composed while the homelab is
/// unreachable, keyed per conversation.
///
/// Pure and deterministic: the coordinator tracks queued `ChatMessage` IDs
/// only (content lives in the persistence layer). On reconnect the caller
/// drains sequentially with `dequeueNext()` so order is preserved and a failed
/// send can be re-queued at the front without duplicates.
public struct OfflineQueueCoordinator: Sendable, Equatable {
    private struct Entry: Equatable {
        let conversationID: UUID
        let messageID: UUID
    }

    /// Global enqueue order; per-conversation FIFO is the filtered projection.
    private var entries: [Entry] = []

    public init() {}

    public var isEmpty: Bool { entries.isEmpty }
    public var count: Int { entries.count }

    /// Queues a message while offline. Duplicate IDs are ignored so a Retry
    /// and the automatic retry racing can never double-send.
    public mutating func enqueue(conversationID: UUID, messageID: UUID) {
        guard !entries.contains(where: { $0.messageID == messageID }) else { return }
        entries.append(Entry(conversationID: conversationID, messageID: messageID))
    }

    /// Queued message IDs for one conversation, in FIFO order.
    public func queuedMessageIDs(in conversationID: UUID) -> [UUID] {
        entries.filter { $0.conversationID == conversationID }.map(\.messageID)
    }

    /// Conversation IDs with queued messages, in order of first enqueue.
    public func conversationIDs() -> [UUID] {
        var seen: Set<UUID> = []
        var result: [UUID] = []
        for entry in entries where !seen.contains(entry.conversationID) {
            seen.insert(entry.conversationID)
            result.append(entry.conversationID)
        }
        return result
    }

    public func contains(messageID: UUID) -> Bool {
        entries.contains { $0.messageID == messageID }
    }

    /// Pops the oldest queued message globally (per-conversation FIFO order
    /// within each conversation is preserved). Call after each successful send
    /// to drain sequentially on reconnect.
    public mutating func dequeueNext() -> QueuedMessage? {
        guard !entries.isEmpty else { return nil }
        let entry = entries.removeFirst()
        return QueuedMessage(conversationID: entry.conversationID, messageID: entry.messageID)
    }

    /// Re-inserts a failed send at the front so ordering survives the failure.
    public mutating func requeueFront(_ message: QueuedMessage) {
        guard !entries.contains(where: { $0.messageID == message.messageID }) else { return }
        entries.insert(
            Entry(conversationID: message.conversationID, messageID: message.messageID),
            at: 0
        )
    }

    /// Removes everything in order, e.g. to hand the backlog to the sender.
    public mutating func drainAll() -> [QueuedMessage] {
        let drained = entries.map {
            QueuedMessage(conversationID: $0.conversationID, messageID: $0.messageID)
        }
        entries.removeAll()
        return drained
    }

    /// Drops a single queued message (e.g. the user deleted it while offline).
    public mutating func remove(messageID: UUID) {
        entries.removeAll { $0.messageID == messageID }
    }

    /// Drops every queued message for one conversation.
    public mutating func removeAll(in conversationID: UUID) {
        entries.removeAll { $0.conversationID == conversationID }
    }

    // MARK: Calm captions

    /// Per-message badge: `Sends when homelab is back`.
    public static func queuedBadgeText(serverName: String) -> String {
        "Sends when \(serverName) is back"
    }

    /// Calm composer caption for a conversation:
    /// - 0 queued: `nil` (no badge)
    /// - 1 queued: `Sends when <serverName> is back`
    /// - N queued: `<N> messages · Sends when <serverName> is back`
    public func caption(serverName: String, in conversationID: UUID) -> String? {
        let queuedCount = queuedMessageIDs(in: conversationID).count
        switch queuedCount {
        case 0:
            return nil
        case 1:
            return Self.queuedBadgeText(serverName: serverName)
        default:
            return "\(queuedCount) messages · \(Self.queuedBadgeText(serverName: serverName))"
        }
    }
}