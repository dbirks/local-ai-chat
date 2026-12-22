import Foundation

public enum AudioServiceError: Error, Equatable, Sendable {
    case microphonePermissionDenied
    case recorderUnavailable
    case playerUnavailable
    case invalidAudio
    case alreadyActive
    case operationFailed(String)
}

/// Injectible recording seam. The stream remains open for the service lifetime
/// so a new dictation can reuse the same view model.
public protocol DictationRecordingService: Sendable {
    var levels: AsyncStream<[Float]> { get }
    func startRecording() async throws
    func stop() async throws -> URL
    func cancel() async
}

public protocol ReadAloudPlayingService: Sendable {
    var state: AsyncStream<ReadAloudState> { get }
    func play(data: Data, messageID: UUID) async throws
    func pause() async
    func resume() async
    func seek(to progress: TimeInterval) async
    func stop() async
}

/// Audio transport seam for realtime clients. Input is raw 24 kHz mono PCM16;
/// output is accepted in the same format and is scheduled locally.
public protocol RealtimeAudioTransportService: Sendable {
    var inputAudio: AsyncStream<Data> { get }
    var amplitude: AsyncStream<Float> { get }
    func start() async throws
    func stop() async
    func pause() async
    func resume() async
    func setMuted(_ muted: Bool) async
    func enqueuePlayback(_ data: Data) async
    func finishPlayback() async
    /// Synchronous by design: barge-in must not wait for a network task.
    func flushPlayback()
}
