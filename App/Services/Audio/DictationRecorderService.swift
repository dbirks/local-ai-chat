#if os(iOS)
import AVFoundation
import AudioToolbox
import Foundation
import LAAudio

/// Records the conservative 16 kHz mono PCM WAV format used by Whisper-compatible
/// backends. All mutable recorder state is confined to `stateQueue`.
public final class DictationRecorderService: DictationRecordingService, @unchecked Sendable {
    private let stateQueue = DispatchQueue(label: "local-ai-chat.dictation", qos: .userInitiated)
    private var recorder: AVAudioRecorder?
    private var outputURL: URL?
    private var meterTimer: DispatchSourceTimer?
    private var metering = AudioMetering()

    private let levelStream: AsyncStream<[Float]>
    private let levelContinuation: AsyncStream<[Float]>.Continuation

    public init() {
        var continuation: AsyncStream<[Float]>.Continuation!
        self.levelStream = AsyncStream { continuation = $0 }
        self.levelContinuation = continuation
    }

    deinit {
        meterTimer?.cancel()
        recorder?.stop()
        if let outputURL { try? FileManager.default.removeItem(at: outputURL) }
        levelContinuation.finish()
    }

    public var levels: AsyncStream<[Float]> {
        levelStream
    }

    public func startRecording() async throws {
        guard try await requestMicrophonePermission() else {
            throw AudioServiceError.microphonePermissionDenied
        }
        do {
            try stateQueue.sync {
                guard recorder == nil else { throw AudioServiceError.alreadyActive }
                if let oldURL = outputURL { try? FileManager.default.removeItem(at: oldURL) }
                try configureSession()

                let url = FileManager.default.temporaryDirectory
                    .appendingPathComponent("dictation-\(UUID().uuidString).wav")
                let settings: [String: Any] = [
                    AVFormatIDKey: kAudioFormatLinearPCM,
                    AVSampleRateKey: 16_000.0,
                    AVNumberOfChannelsKey: 1,
                    AVLinearPCMBitDepthKey: 16,
                    AVLinearPCMIsBigEndianKey: false,
                    AVLinearPCMIsFloatKey: false,
                    AVLinearPCMIsNonInterleaved: false
                ]
                let newRecorder = try AVAudioRecorder(url: url, settings: settings)
                newRecorder.isMeteringEnabled = true
                guard newRecorder.prepareToRecord(), newRecorder.record() else {
                    throw AudioServiceError.operationFailed("The recorder could not start")
                }
                recorder = newRecorder
                outputURL = url
                metering.reset()
                startMeterTimer()
            }
        } catch {
            stateQueue.async {
                self.stopMeterTimer()
                self.recorder?.stop()
                self.recorder = nil
            }
            throw error
        }
    }

    public func stop() async throws -> URL {
        try stateQueue.sync {
            guard let recorder, let url = outputURL else {
                throw AudioServiceError.recorderUnavailable
            }
            recorder.stop()
            stopMeterTimer()
            self.recorder = nil
            return url
        }
    }

    public func cancel() async {
        stateQueue.sync {
            recorder?.stop()
            recorder = nil
            stopMeterTimer()
            if let outputURL { try? FileManager.default.removeItem(at: outputURL) }
            outputURL = nil
            metering.reset()
        }
    }

    private func requestMicrophonePermission() async -> Bool {
        let session = AVAudioSession.sharedInstance()
        if session.recordPermission == .granted { return true }
        if session.recordPermission == .denied { return false }
        return await withCheckedContinuation { continuation in
            session.requestRecordPermission { granted in
                continuation.resume(returning: granted)
            }
        }
    }

    private func configureSession() throws {
        let session = AVAudioSession.sharedInstance()
        let fallbackOptions: AVAudioSession.CategoryOptions = [
            .defaultToSpeaker,
            .allowBluetoothHFP
        ]
        var options = fallbackOptions
        if #available(iOS 26.0, *) {
            options.insert(.bluetoothHighQualityRecording)
        }
        do {
            try session.setCategory(.playAndRecord, mode: .default, options: options)
        } catch {
            // Some routes do not advertise high-quality recording. Retry with the
            // universally supported HFP option instead of losing dictation.
            try session.setCategory(.playAndRecord, mode: .default, options: fallbackOptions)
        }
        try session.setActive(true)
    }

    private func startMeterTimer() {
        stopMeterTimer()
        let timer = DispatchSource.makeTimerSource(queue: stateQueue)
        timer.schedule(deadline: .now() + 1.0 / 30.0, repeating: 1.0 / 30.0, leeway: .milliseconds(5))
        timer.setEventHandler { [weak self] in
            self?.pollMeters()
        }
        timer.resume()
        meterTimer = timer
    }

    private func stopMeterTimer() {
        meterTimer?.cancel()
        meterTimer = nil
    }

    private func pollMeters() {
        guard let recorder, recorder.isRecording else { return }
        recorder.updateMeters()
        let decibels = recorder.averagePower(forChannel: 0)
        _ = metering.append(dbFS: Double(decibels))
        levelContinuation.yield(metering.bars)
    }
}
#endif
