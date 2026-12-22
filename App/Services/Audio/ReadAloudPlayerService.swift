#if os(iOS)
import AVFoundation
import Foundation
import LAAudio

/// Plays a completely downloaded MP3/WAV response and keeps the mini-player state
/// synchronized with playback, interruptions, and route changes.
public final class ReadAloudPlayerService: ReadAloudPlayingService, @unchecked Sendable {
    private let stateQueue = DispatchQueue(label: "local-ai-chat.read-aloud", qos: .userInitiated)
    private var player: AVAudioPlayer?
    private var temporaryURL: URL?
    private var progressTimer: DispatchSourceTimer?
    private var currentState: ReadAloudState = .idle
    private var resumeAfterInterruption = false
    private var observers: [NSObjectProtocol] = []

    private let stateStream: AsyncStream<ReadAloudState>
    private let stateContinuation: AsyncStream<ReadAloudState>.Continuation

    public init() {
        var continuation: AsyncStream<ReadAloudState>.Continuation!
        self.stateStream = AsyncStream { continuation = $0 }
        self.stateContinuation = continuation
        registerObservers()
    }

    deinit {
        progressTimer?.cancel()
        player?.stop()
        if let temporaryURL { try? FileManager.default.removeItem(at: temporaryURL) }
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        stateContinuation.finish()
    }

    public var state: AsyncStream<ReadAloudState> {
        stateStream
    }

    public func play(data: Data, messageID: UUID) async throws {
        guard !data.isEmpty else { throw AudioServiceError.invalidAudio }
        try stateQueue.sync {
            stopLocked()
            currentState = .loading(messageID: messageID)
            publishState()
            do {
                try configureSession()
                let extensionName = isWAV(data) ? "wav" : "mp3"
                let url = FileManager.default.temporaryDirectory
                    .appendingPathComponent("read-aloud-\(messageID.uuidString).\(extensionName)")
                try data.write(to: url, options: .atomic)
                temporaryURL = url
                let newPlayer = try AVAudioPlayer(contentsOf: url)
                newPlayer.prepareToPlay()
                guard newPlayer.play() else {
                    throw AudioServiceError.operationFailed("The audio player could not start")
                }
                player = newPlayer
                currentState = .playing(
                    messageID: messageID,
                    progress: newPlayer.currentTime,
                    duration: newPlayer.duration
                )
                publishState()
                startProgressTimer()
            } catch {
                player?.stop()
                player = nil
                if let temporaryURL { try? FileManager.default.removeItem(at: temporaryURL) }
                temporaryURL = nil
                currentState = .failed(error.localizedDescription)
                publishState()
                throw error
            }
        }
    }

    public func pause() async {
        stateQueue.sync {
            pauseLocked()
            resumeAfterInterruption = false
        }
    }

    public func resume() async {
        stateQueue.sync {
            resumeLocked()
        }
    }

    public func seek(to progress: TimeInterval) async {
        stateQueue.sync {
            guard let player else { return }
            let duration = max(0, player.duration)
            let clamped = min(duration, max(0, progress))
            player.currentTime = clamped
            switch currentState {
            case .playing(let id, _, _):
                currentState = .playing(messageID: id, progress: clamped, duration: duration)
            case .paused(let id, _, _):
                currentState = .paused(messageID: id, progress: clamped, duration: duration)
            default:
                break
            }
            publishState()
        }
    }

    public func stop() async {
        stateQueue.sync {
            stopLocked()
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    private func configureSession() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .default, options: [])
        try session.setActive(true)
    }

    private func isWAV(_ data: Data) -> Bool {
        Array(data.prefix(4)) == [82, 73, 70, 70] // RIFF
    }

    private func pauseLocked() {
        guard let player, player.isPlaying else { return }
        player.pause()
        guard case .playing(let id, _, let duration) = currentState else { return }
        currentState = .paused(messageID: id, progress: player.currentTime, duration: duration)
        publishState()
    }

    private func resumeLocked() {
        guard let player, case .paused = currentState else { return }
        do {
            try AVAudioSession.sharedInstance().setActive(true)
            guard player.play() else { return }
            guard case .paused(let id, _, let duration) = currentState else { return }
            currentState = .playing(messageID: id, progress: player.currentTime, duration: duration)
            resumeAfterInterruption = false
            publishState()
            startProgressTimer()
        } catch {
            currentState = .failed(error.localizedDescription)
            publishState()
        }
    }

    private func stopLocked() {
        progressTimer?.cancel()
        progressTimer = nil
        player?.stop()
        player = nil
        if let temporaryURL { try? FileManager.default.removeItem(at: temporaryURL) }
        temporaryURL = nil
        resumeAfterInterruption = false
        currentState = .idle
        publishState()
    }

    private func startProgressTimer() {
        progressTimer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: stateQueue)
        timer.schedule(deadline: .now() + 1.0 / 30.0, repeating: 1.0 / 30.0, leeway: .milliseconds(5))
        timer.setEventHandler { [weak self] in
            self?.pollPlayback()
        }
        timer.resume()
        progressTimer = timer
    }

    private func pollPlayback() {
        guard let player else { return }
        if player.isPlaying {
            guard case .playing(let id, _, _) = currentState else { return }
            currentState = .playing(
                messageID: id,
                progress: player.currentTime,
                duration: player.duration
            )
            publishState()
        } else if case .playing = currentState {
            stopLocked()
        }
    }

    private func publishState() {
        stateContinuation.yield(currentState)
    }

    private func registerObservers() {
        let interruption = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil,
            queue: nil
        ) { [weak self] notification in
            guard let self else { return }
            let type = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let options = notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            self.stateQueue.async {
                self.handleInterruption(typeRawValue: type, optionsRawValue: options)
            }
        }
        observers.append(interruption)
        let routeChange = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            guard let self else { return }
            self.stateQueue.async {
                self.handleRouteChange()
            }
        }
        observers.append(routeChange)
    }

    private func handleInterruption(typeRawValue: UInt?, optionsRawValue: UInt) {
        guard let type = typeRawValue else { return }
        if type == AVAudioSession.InterruptionType.began.rawValue {
            let shouldResume = player?.isPlaying == true
            pauseLocked()
            resumeAfterInterruption = shouldResume
        } else if type == AVAudioSession.InterruptionType.ended.rawValue {
            let shouldResume = optionsRawValue & AVAudioSession.InterruptionOptions.shouldResume.rawValue != 0
            if shouldResume, resumeAfterInterruption {
                resumeAfterInterruption = false
                resumeLocked()
            } else {
                resumeAfterInterruption = false
            }
        }
    }

    private func handleRouteChange() {
        guard player?.isPlaying == true else { return }
        pauseLocked()
        resumeAfterInterruption = false
    }
}
#endif
