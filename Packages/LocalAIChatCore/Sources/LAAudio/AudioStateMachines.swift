import Foundation

public enum DictationPhase: Equatable, Sendable {
    case idle
    case recording(elapsed: TimeInterval, levels: [Float])
    case transcribing
    case failed(String)
}

public struct DictationStateMachine: Sendable {
    public private(set) var phase: DictationPhase

    public init(phase: DictationPhase = .idle) {
        self.phase = phase
    }

    @discardableResult
    public mutating func start() -> DictationPhase? {
        switch phase {
        case .idle, .failed:
            phase = .recording(elapsed: 0, levels: [])
            return phase
        default:
            return nil
        }
    }

    @discardableResult
    public mutating func update(elapsed: TimeInterval, levels: [Float]) -> DictationPhase? {
        guard case .recording = phase, elapsed.isFinite, elapsed >= 0 else { return nil }
        phase = .recording(elapsed: elapsed, levels: levels)
        return phase
    }

    @discardableResult
    public mutating func transcribe() -> DictationPhase? {
        guard case .recording = phase else { return nil }
        phase = .transcribing
        return phase
    }

    @discardableResult
    public mutating func finish() -> DictationPhase? {
        guard phase == .transcribing else { return nil }
        phase = .idle
        return phase
    }

    @discardableResult
    public mutating func fail(_ message: String) -> DictationPhase {
        phase = .failed(message)
        return phase
    }

    public mutating func reset() {
        phase = .idle
    }
}

public enum ReadAloudState: Equatable, Sendable {
    case idle
    case loading(messageID: UUID)
    case playing(messageID: UUID, progress: Double, duration: TimeInterval)
    case paused(messageID: UUID, progress: Double, duration: TimeInterval)
    case failed(String)
}

public struct ReadAloudStateMachine: Sendable {
    public private(set) var state: ReadAloudState

    public init(state: ReadAloudState = .idle) {
        self.state = state
    }

    @discardableResult
    public mutating func load(messageID: UUID) -> ReadAloudState? {
        switch state {
        case .idle, .failed:
            state = .loading(messageID: messageID)
            return state
        default:
            return nil
        }
    }

    @discardableResult
    public mutating func play(
        messageID: UUID,
        progress: Double,
        duration: TimeInterval
    ) -> ReadAloudState? {
        switch state {
        case .idle:
            break
        case .loading(let loadingID) where loadingID == messageID:
            break
        default:
            return nil
        }
        guard validProgress(progress, duration: duration) else { return nil }
        state = .playing(messageID: messageID, progress: progress, duration: duration)
        return state
    }

    @discardableResult
    public mutating func pause() -> ReadAloudState? {
        guard case .playing(let id, let progress, let duration) = state else { return nil }
        state = .paused(messageID: id, progress: progress, duration: duration)
        return state
    }

    @discardableResult
    public mutating func resume() -> ReadAloudState? {
        guard case .paused(let id, let progress, let duration) = state else { return nil }
        state = .playing(messageID: id, progress: progress, duration: duration)
        return state
    }

    @discardableResult
    public mutating func seek(to progress: Double) -> ReadAloudState? {
        switch state {
        case .playing(let id, _, let duration):
            guard validProgress(progress, duration: duration) else { return nil }
            state = .playing(messageID: id, progress: progress, duration: duration)
        case .paused(let id, _, let duration):
            guard validProgress(progress, duration: duration) else { return nil }
            state = .paused(messageID: id, progress: progress, duration: duration)
        default:
            return nil
        }
        return state
    }

    @discardableResult
    public mutating func finish() -> ReadAloudState? {
        switch state {
        case .playing, .paused:
            state = .idle
            return state
        default:
            return nil
        }
    }

    @discardableResult
    public mutating func fail(_ message: String) -> ReadAloudState {
        state = .failed(message)
        return state
    }

    public mutating func reset() {
        state = .idle
    }

    private func validProgress(_ progress: Double, duration: TimeInterval) -> Bool {
        progress.isFinite && duration.isFinite && duration >= 0 && progress >= 0 && progress <= duration
    }
}

public enum LiveVoiceAction: Equatable, Sendable {
    case none
    case flushPlaybackAndCancel
    case startListening
    case pause
    case resume
    case end
}

public typealias LiveVoiceTransition = LiveVoiceAction

public enum LiveVoicePhase: Equatable, Sendable {
    case connecting
    case listening
    case thinking
    case speaking
    case muted
    case paused
    case ended
    case failed(String)

    /// Barge-in is handled synchronously by the caller so playback can stop
    /// before any network cancellation work is scheduled.
    public mutating func userSpeechStarted() -> LiveVoiceAction {
        switch self {
        case .speaking, .thinking, .paused, .muted:
            self = .listening
            return .flushPlaybackAndCancel
        default:
            return .none
        }
    }
}

public enum LiveVoiceEvent: Equatable, Sendable {
    case connected
    case speechStarted
    case speechStopped
    case thinking
    case speaking
    case mute
    case unmute
    case pause
    case resume
    case end
    case failed(String)
}

public struct LiveVoiceStateMachine: Sendable {
    public private(set) var phase: LiveVoicePhase

    public init(phase: LiveVoicePhase = .connecting) {
        self.phase = phase
    }

    @discardableResult
    public mutating func transition(_ event: LiveVoiceEvent) -> LiveVoiceAction {
        switch event {
        case .speechStarted:
            return userSpeechStarted()
        case .speechStopped:
            if phase == .listening { phase = .thinking }
            return .none
        case .connected:
            if phase == .connecting { phase = .listening }
            return phase == .listening ? .startListening : .none
        case .thinking:
            if phase == .listening || phase == .speaking { phase = .thinking }
            return .none
        case .speaking:
            if phase == .thinking || phase == .listening { phase = .speaking }
            return .none
        case .mute:
            return setMuted(true)
        case .unmute:
            return setMuted(false)
        case .pause:
            return pause()
        case .resume:
            return resume()
        case .end:
            return end()
        case .failed(let message):
            phase = .failed(message)
            return .end
        }
    }

    @discardableResult
    public mutating func userSpeechStarted() -> LiveVoiceAction {
        phase.userSpeechStarted()
    }

    @discardableResult
    public mutating func setMuted(_ muted: Bool) -> LiveVoiceAction {
        if muted {
            switch phase {
            case .listening, .thinking, .speaking:
                phase = .muted
            default:
                break
            }
        } else if phase == .muted {
            phase = .listening
        }
        return .none
    }

    @discardableResult
    public mutating func pause() -> LiveVoiceAction {
        if phase == .listening || phase == .thinking || phase == .speaking || phase == .muted {
            phase = .paused
            return .pause
        }
        return .none
    }

    @discardableResult
    public mutating func resume() -> LiveVoiceAction {
        guard phase == .paused else { return .none }
        phase = .listening
        return .resume
    }

    @discardableResult
    public mutating func end() -> LiveVoiceAction {
        guard phase != .ended else { return .none }
        phase = .ended
        return .end
    }

    public mutating func reset() {
        phase = .connecting
    }
}
