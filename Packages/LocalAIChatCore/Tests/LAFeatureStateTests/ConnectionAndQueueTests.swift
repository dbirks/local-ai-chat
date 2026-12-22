import Foundation
import Testing
import LACModels
import LAFeatureState

// MARK: - Connection state machine & backoff

@Test func backoffFollowsTheCappedExponentialSchedule() {
    var machine = ConnectionStateMachine()
    let expectedDelays = [4, 8, 15, 30, 60, 60, 60]
    for (index, delay) in expectedDelays.enumerated() {
        machine.markFailed(error: "boom \(index)")
        #expect(
            machine.state == .unreachable(
                retryInSeconds: delay,
                attempt: index + 1,
                lastError: "boom \(index)"
            ),
            "failure \(index + 1) should wait \(delay)s"
        )
        // Tick the countdown down to zero; the attempt then starts.
        for _ in 0..<delay {
            machine.tickSecond()
        }
        #expect(machine.isRetrying, "countdown must start an attempt at zero")
    }
}

@Test func manualRetryStartsImmediatelyAndResetsTheSchedule() {
    var machine = ConnectionStateMachine()
    machine.markFailed(error: "first")
    for _ in 0..<4 { machine.tickSecond() }
    #expect(machine.isRetrying)
    machine.markFailed(error: "second")
    #expect(machine.state == .unreachable(retryInSeconds: 8, attempt: 2, lastError: "second"))

    machine.triggerManualRetry()
    #expect(machine.isRetrying)
    machine.markFailed(error: "third")
    #expect(
        machine.state == .unreachable(retryInSeconds: 4, attempt: 1, lastError: "third"),
        "manual retry must reset the backoff schedule"
    )
}

@Test func markConnectedRestoresHealthAndResetsBackoff() {
    var machine = ConnectionStateMachine()
    machine.markFailed(error: "down")
    machine.markFailed(error: "down again")
    machine.markConnected(latencyMs: 42)
    #expect(machine.state == .connected(latencyMs: 42))
    #expect(machine.isConnected)
    #expect(machine.retryCountdownText == nil)
    machine.tickSecond()
    #expect(machine.state == .connected(latencyMs: 42), "ticking while connected does nothing")

    machine.markFailed(error: "down once more")
    #expect(
        machine.state == .unreachable(retryInSeconds: 4, attempt: 1, lastError: "down once more"),
        "backoff must restart after recovery"
    )
}

@Test func tickOnlyAdvancesUnreachableCountdowns() {
    var machine = ConnectionStateMachine()
    #expect(machine.state == .unreachable(retryInSeconds: 4, attempt: 0, lastError: nil))
    machine.tickSecond()
    #expect(machine.state == .unreachable(retryInSeconds: 3, attempt: 0, lastError: nil))
    machine.markFailed(error: "probe timeout")
    #expect(machine.retryCountdownText == "Retrying in 4 s")
    for _ in 0..<4 { machine.tickSecond() }
    #expect(machine.isRetrying)
    machine.tickSecond()
    #expect(machine.isRetrying, "an in-flight attempt is not re-counted down")
    machine.markConnected(latencyMs: 7)
    machine.tickSecond()
    #expect(machine.state == .connected(latencyMs: 7))
}

@Test func countdownTextTracksTheUnreachableState() {
    var machine = ConnectionStateMachine()
    #expect(machine.retryCountdownText == "Retrying in 4 s")
    machine.triggerManualRetry()
    #expect(machine.retryCountdownText == nil)
}

// MARK: - Partial-feature notices

@Test func partialFeatureNoticeIsOneTimePerIncidentAndReArmsAfterRecovery() {
    var machine = ConnectionStateMachine()
    machine.markFeatureFailed(.dictation)
    #expect(machine.degradedFeatures == [.dictation])
    let notices = machine.visibleFeatureNotices
    #expect(notices.count == 1)
    #expect(notices.first?.modality == .dictation)
    #expect(notices.first?.title == "Dictation isn’t responding")
    #expect(notices.first?.body == "The mic is hidden until it’s back. Chat works as normal.")

    // Repeated failures during the same incident stay silent.
    machine.markFeatureFailed(.dictation)
    #expect(machine.visibleFeatureNotices.count == 1)

    // Dismissal hides the notice but keeps the feature degraded.
    machine.dismissFeatureNotice(for: .dictation)
    #expect(machine.visibleFeatureNotices.isEmpty)
    #expect(machine.degradedFeatures == [.dictation])

    // Only a successful background probe recovers and re-arms the notice.
    machine.markFeatureRecovered(.dictation)
    #expect(machine.degradedFeatures.isEmpty)
    machine.markFeatureFailed(.dictation)
    #expect(machine.visibleFeatureNotices.count == 1, "a new incident must produce a fresh notice")
}

@Test func unsupportedModalitiesNeverProducePartialNotices() {
    var machine = ConnectionStateMachine()
    machine.markFeatureFailed(.chat)
    machine.markFeatureFailed(.vision)
    #expect(machine.degradedFeatures.isEmpty)
    #expect(machine.visibleFeatureNotices.isEmpty)
    #expect(PartialFeatureNoticeTracker.supportedModalities == [
        .dictation, .speech, .imageGeneration, .realtime
    ])
}

@Test func noticesAreIndependentPerModality() {
    var machine = ConnectionStateMachine()
    machine.markFeatureFailed(.dictation)
    machine.markFeatureFailed(.speech)
    machine.markFeatureFailed(.realtime)
    #expect(machine.degradedFeatures == [.dictation, .speech, .realtime])
    // Stable order follows FeatureModality declaration order.
    #expect(machine.visibleFeatureNotices.map(\.modality) == [.dictation, .speech, .realtime])

    machine.dismissFeatureNotice(for: .speech)
    #expect(machine.visibleFeatureNotices.map(\.modality) == [.dictation, .realtime])
    #expect(machine.degradedFeatures == [.dictation, .speech, .realtime])

    machine.markFeatureRecovered(.speech)
    #expect(machine.degradedFeatures == [.dictation, .realtime])
    #expect(machine.visibleFeatureNotices.map(\.modality) == [.dictation, .realtime])
}

@Test func partialFailureDoesNotDisturbTheConnectionState() {
    var machine = ConnectionStateMachine()
    machine.markConnected(latencyMs: 30)
    machine.markFeatureFailed(.imageGeneration)
    #expect(machine.state == .connected(latencyMs: 30), "one feature down must not trigger offline")
    #expect(machine.visibleFeatureNotices.first?.title == "Image generation isn’t responding")
}

// MARK: - Offline queue coordinator

private func queuedMessage(_ conversationID: UUID, _ index: Int) -> ChatMessage {
    ChatMessage(
        id: UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", index))!,
        conversationID: conversationID,
        role: .user,
        content: "queued \(index)",
        status: .queued
    )
}

@Test func queuePreservesFIFOOrderPerConversation() {
    var queue = OfflineQueueCoordinator()
    let conversationA = UUID()
    let conversationB = UUID()
    let a1 = queuedMessage(conversationA, 1)
    let b1 = queuedMessage(conversationB, 2)
    let a2 = queuedMessage(conversationA, 3)
    let b2 = queuedMessage(conversationB, 4)

    queue.enqueue(conversationID: conversationA, messageID: a1.id)
    queue.enqueue(conversationID: conversationB, messageID: b1.id)
    queue.enqueue(conversationID: conversationA, messageID: a2.id)
    queue.enqueue(conversationID: conversationB, messageID: b2.id)

    #expect(queue.count == 4)
    #expect(queue.queuedMessageIDs(in: conversationA) == [a1.id, a2.id])
    #expect(queue.queuedMessageIDs(in: conversationB) == [b1.id, b2.id])
    #expect(queue.conversationIDs() == [conversationA, conversationB])
    #expect(queue.contains(messageID: a2.id))
    #expect(!queue.contains(messageID: queuedMessage(conversationA, 99).id))
}

@Test func duplicateEnqueueIsIgnoredToAvoidDoubleSends() {
    var queue = OfflineQueueCoordinator()
    let conversation = UUID()
    let message = queuedMessage(conversation, 1)
    queue.enqueue(conversationID: conversation, messageID: message.id)
    queue.enqueue(conversationID: conversation, messageID: message.id)
    #expect(queue.count == 1)
    #expect(queue.queuedMessageIDs(in: conversation) == [message.id])
}

@Test func drainOnReconnectSendsSequentiallyInOrder() {
    var queue = OfflineQueueCoordinator()
    let conversationA = UUID()
    let conversationB = UUID()
    let ids = (1...3).map { queuedMessage(conversationA, $0).id }
    let b1 = queuedMessage(conversationB, 4).id
    queue.enqueue(conversationID: conversationA, messageID: ids[0])
    queue.enqueue(conversationID: conversationA, messageID: ids[1])
    queue.enqueue(conversationID: conversationB, messageID: b1)
    queue.enqueue(conversationID: conversationA, messageID: ids[2])

    var drained: [QueuedMessage] = []
    while let next = queue.dequeueNext() {
        drained.append(next)
    }
    #expect(drained.map(\.messageID) == [ids[0], ids[1], b1, ids[2]])
    #expect(drained.map(\.conversationID) == [conversationA, conversationA, conversationB, conversationA])
    #expect(queue.isEmpty)
    #expect(queue.dequeueNext() == nil)
    #expect(queue.caption(serverName: "homelab", in: conversationA) == nil)
}

@Test func requeueFrontPreservesOrderAfterAFailedSend() {
    var queue = OfflineQueueCoordinator()
    let conversation = UUID()
    let first = queuedMessage(conversation, 1)
    let second = queuedMessage(conversation, 2)
    queue.enqueue(conversationID: conversation, messageID: first.id)
    queue.enqueue(conversationID: conversation, messageID: second.id)

    let popped = queue.dequeueNext()
    #expect(popped?.messageID == first.id)
    queue.requeueFront(popped!)
    // Re-enqueuing the same message is a no-op.
    queue.requeueFront(popped!)
    #expect(queue.queuedMessageIDs(in: conversation) == [first.id, second.id])
}

@Test func captionsStayCalmAndPerConversation() {
    var queue = OfflineQueueCoordinator()
    let conversationA = UUID()
    let conversationB = UUID()
    #expect(queue.caption(serverName: "homelab", in: conversationA) == nil)

    let a1 = queuedMessage(conversationA, 1)
    let a2 = queuedMessage(conversationA, 2)
    let b1 = queuedMessage(conversationB, 3)
    queue.enqueue(conversationID: conversationA, messageID: a1.id)
    #expect(queue.caption(serverName: "homelab", in: conversationA) == "Sends when homelab is back")
    #expect(queue.caption(serverName: "homelab", in: conversationB) == nil)

    queue.enqueue(conversationID: conversationA, messageID: a2.id)
    queue.enqueue(conversationID: conversationB, messageID: b1.id)
    #expect(queue.caption(serverName: "homelab", in: conversationA) == "2 messages · Sends when homelab is back")
    #expect(queue.caption(serverName: "homelab", in: conversationB) == "Sends when homelab is back")
    #expect(OfflineQueueCoordinator.queuedBadgeText(serverName: "my server") == "Sends when my server is back")
}

@Test func removeOperationsDropQueuedMessages() {
    var queue = OfflineQueueCoordinator()
    let conversationA = UUID()
    let conversationB = UUID()
    let a1 = queuedMessage(conversationA, 1)
    let a2 = queuedMessage(conversationA, 2)
    let b1 = queuedMessage(conversationB, 3)
    queue.enqueue(conversationID: conversationA, messageID: a1.id)
    queue.enqueue(conversationID: conversationA, messageID: a2.id)
    queue.enqueue(conversationID: conversationB, messageID: b1.id)

    queue.remove(messageID: a1.id)
    #expect(queue.queuedMessageIDs(in: conversationA) == [a2.id])
    queue.removeAll(in: conversationA)
    #expect(queue.conversationIDs() == [conversationB])
    #expect(queue.caption(serverName: "homelab", in: conversationA) == nil)
}

@Test func drainAllReturnsEverythingInOrder() {
    var queue = OfflineQueueCoordinator()
    let conversation = UUID()
    let ids = (1...3).map { queuedMessage(conversation, $0).id }
    for id in ids {
        queue.enqueue(conversationID: conversation, messageID: id)
    }
    let drained = queue.drainAll()
    #expect(drained.map(\.messageID) == ids)
    #expect(queue.isEmpty)
}
