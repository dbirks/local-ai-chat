import Foundation
import LACModels

/// Whole-server connection health, as tracked by the homelab connection monitor.
public enum ConnectionState: Sendable, Equatable {
    /// Reachable; `latencyMs` is the last successful probe round-trip time.
    case connected(latencyMs: Int)
    /// Unreachable. The banner shows `Retrying in \(retryInSeconds) s`;
    /// `attempt` counts consecutive failures and `lastError` the latest message.
    case unreachable(retryInSeconds: Int, attempt: Int, lastError: String?)
    /// A probe is in flight (countdown hit zero or the user tapped Retry).
    case retrying
}

/// A one-time, dismissible notice for a single-feature (partial) failure.
public struct PartialFeatureNotice: Sendable, Equatable, Identifiable {
    public var id: FeatureModality { modality }
    public let modality: FeatureModality
    public let title: String
    public let body: String

    public init(modality: FeatureModality, title: String, body: String) {
        self.modality = modality
        self.title = title
        self.body = body
    }
}

/// Tracks partial-feature failure incidents: one dismissible notice per
/// incident, re-armed only after a background probe succeeds again.
///
/// A single feature failure never triggers the whole-server offline banner;
/// only the affected control is hidden. Chat, vision, and unknown modalities
/// are not partial-feature notices (they go through the connection state).
public struct PartialFeatureNoticeTracker: Sendable, Equatable {
    /// Modalities that can produce a partial-feature notice.
    public static let supportedModalities: Set<FeatureModality> = [
        .dictation, .speech, .imageGeneration, .realtime
    ]

    private struct Incident: Equatable {
        var notice: PartialFeatureNotice
        var isDismissed: Bool
    }

    private var incidents: [FeatureModality: Incident] = [:]
    private(set) var degradedModalities: Set<FeatureModality> = []

    public init() {}

    /// Marks a feature unhealthy. The first failure of an incident shows its
    /// notice; repeated failures while the incident is active stay silent.
    public mutating func markFailed(_ modality: FeatureModality) {
        guard Self.supportedModalities.contains(modality) else { return }
        degradedModalities.insert(modality)
        guard incidents[modality] == nil else { return }
        incidents[modality] = Incident(
            notice: Self.defaultNotice(for: modality),
            isDismissed: false
        )
    }

    /// Dismissal hides the notice for the current incident only; the feature
    /// stays degraded until a probe recovers it.
    public mutating func dismissNotice(for modality: FeatureModality) {
        guard var incident = incidents[modality] else { return }
        incident.isDismissed = true
        incidents[modality] = incident
    }

    /// Background probe succeeded: clear the incident silently and re-arm so a
    /// future failure can produce a fresh notice.
    public mutating func markRecovered(_ modality: FeatureModality) {
        guard Self.supportedModalities.contains(modality) else { return }
        incidents[modality] = nil
        degradedModalities.remove(modality)
    }

    /// Notices that are currently active and not dismissed, in stable order.
    public var visibleNotices: [PartialFeatureNotice] {
        FeatureModality.allCases.compactMap { modality in
            guard let incident = incidents[modality], !incident.isDismissed else { return nil }
            return incident.notice
        }
    }

    public var isTrackingAny: Bool {
        !incidents.isEmpty
    }

    private static func defaultNotice(for modality: FeatureModality) -> PartialFeatureNotice {
        switch modality {
        case .dictation:
            return PartialFeatureNotice(
                modality: .dictation,
                title: "Dictation isn’t responding",
                body: "The mic is hidden until it’s back. Chat works as normal."
            )
        case .speech:
            return PartialFeatureNotice(
                modality: .speech,
                title: "Read aloud isn’t responding",
                body: "The read-aloud button is hidden until it’s back. Chat works as normal."
            )
        case .imageGeneration:
            return PartialFeatureNotice(
                modality: .imageGeneration,
                title: "Image generation isn’t responding",
                body: "Create image is hidden until it’s back. Chat works as normal."
            )
        case .realtime:
            return PartialFeatureNotice(
                modality: .realtime,
                title: "Live voice isn’t responding",
                body: "Live voice is hidden until it’s back. Chat works as normal."
            )
        case .chat, .vision:
            // Unreachable: filtered by `supportedModalities`.
            return PartialFeatureNotice(
                modality: modality,
                title: modality.rawValue,
                body: ""
            )
        }
    }
}

/// Pure, deterministic homelab connection state machine with a capped
/// exponential backoff schedule and the partial-feature notice tracker.
///
/// Driven by explicit events: `tickSecond()` advances the retry countdown,
/// `markFailed(error:)` records a probe/request failure, `markConnected`
/// records success, and `triggerManualRetry()` starts an immediate attempt
/// and resets the schedule.
public struct ConnectionStateMachine: Sendable, Equatable {
    /// Capped exponential backoff: 4 s → 8 s → 15 s → 30 s → 60 s, then holds.
    public static let backoffScheduleSeconds: [Int] = [4, 8, 15, 30, 60]

    public private(set) var state: ConnectionState
    public private(set) var noticeTracker = PartialFeatureNoticeTracker()

    /// Consecutive failure count (source of truth for the backoff index).
    private var failureCount: Int

    public init(
        state: ConnectionState = .unreachable(retryInSeconds: 4, attempt: 0, lastError: nil),
        failureCount: Int = 0
    ) {
        self.state = state
        self.failureCount = max(0, failureCount)
    }

    public var isConnected: Bool {
        if case .connected = state { return true }
        return false
    }

    public var isRetrying: Bool {
        if case .retrying = state { return true }
        return false
    }

    /// `Retrying in \(seconds) s` while unreachable, else nil.
    public var retryCountdownText: String? {
        guard case let .unreachable(retryInSeconds, _, _) = state else { return nil }
        return "Retrying in \(retryInSeconds) s"
    }

    /// Records a successful probe; resets the backoff schedule.
    public mutating func markConnected(latencyMs: Int) {
        state = .connected(latencyMs: latencyMs)
        failureCount = 0
    }

    /// Records a failed probe or request: remain offline, increase the
    /// backoff, and keep messages queued.
    public mutating func markFailed(error: String? = nil) {
        failureCount += 1
        let delay = Self.backoffScheduleSeconds[
            min(failureCount - 1, Self.backoffScheduleSeconds.count - 1)
        ]
        state = .unreachable(retryInSeconds: delay, attempt: failureCount, lastError: error)
    }

    /// Manual Retry starts immediately and resets the backoff schedule.
    public mutating func triggerManualRetry() {
        failureCount = 0
        state = .retrying
    }

    /// Advances the retry countdown by one second. At zero, a new attempt
    /// starts (`.retrying`); a connected or in-flight machine does nothing.
    public mutating func tickSecond() {
        guard case let .unreachable(retryInSeconds, attempt, lastError) = state else { return }
        if retryInSeconds <= 1 {
            state = .retrying
        } else {
            state = .unreachable(
                retryInSeconds: retryInSeconds - 1,
                attempt: attempt,
                lastError: lastError
            )
        }
    }

    // MARK: Partial-feature notices (forwarding for convenience)

    public var degradedFeatures: Set<FeatureModality> {
        noticeTracker.degradedModalities
    }

    public var visibleFeatureNotices: [PartialFeatureNotice] {
        noticeTracker.visibleNotices
    }

    public mutating func markFeatureFailed(_ modality: FeatureModality) {
        noticeTracker.markFailed(modality)
    }

    public mutating func markFeatureRecovered(_ modality: FeatureModality) {
        noticeTracker.markRecovered(modality)
    }

    public mutating func dismissFeatureNotice(for modality: FeatureModality) {
        noticeTracker.dismissNotice(for: modality)
    }
}
