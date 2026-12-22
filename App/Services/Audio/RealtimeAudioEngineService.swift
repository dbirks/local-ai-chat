#if os(iOS)
import AVFoundation
import Foundation
import LAAudio

/// Full-duplex live-voice audio engine. The render tap only snapshots bytes;
/// conversion, resampling, metering, and player scheduling stay on `stateQueue`.
public final class RealtimeAudioEngineService: RealtimeAudioTransportService, @unchecked Sendable {
    private static let targetSampleRate = 24_000.0
    private static let inputChunkFrames = 480 // 20 ms at 24 kHz
    private static let playbackPrimeFrames = 2_400 // 100 ms jitter buffer

    private let stateQueue: DispatchQueue
    private let queueKey = DispatchSpecificKey<Void>()
    private let targetFormat: AVAudioFormat
    private let playbackRing: PCM16RingBuffer

    private var engine: AVAudioEngine?
    private var playerNode: AVAudioPlayerNode?
    private var converter: AVAudioConverter?
    private var pendingInput = Data()
    private var pendingPlayback = Data()
    private var trailingPlaybackByte = Data()
    private var playbackPrimed = false
    private var metering = AudioMetering()
    private var muted = false
    private var running = false
    private var needsEngineRebuild = false
    private var resumeAfterInterruption = false
    private var observers: [NSObjectProtocol] = []

    private let inputStream: AsyncStream<Data>
    private let inputContinuation: AsyncStream<Data>.Continuation
    private let amplitudeStream: AsyncStream<Float>
    private let amplitudeContinuation: AsyncStream<Float>.Continuation

    public init() {
        let queue = DispatchQueue(label: "local-ai-chat.realtime-audio", qos: .userInitiated)
        queue.setSpecific(key: queueKey, value: ())
        self.stateQueue = queue
        self.targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatInt16,
            sampleRate: Self.targetSampleRate,
            channels: 1,
            interleaved: true
        )!
        self.playbackRing = PCM16RingBuffer(capacityFrames: 48_000, sampleRate: Self.targetSampleRate)

        var inputContinuation: AsyncStream<Data>.Continuation!
        self.inputStream = AsyncStream { inputContinuation = $0 }
        self.inputContinuation = inputContinuation
        var amplitudeContinuation: AsyncStream<Float>.Continuation!
        self.amplitudeStream = AsyncStream { amplitudeContinuation = $0 }
        self.amplitudeContinuation = amplitudeContinuation
        registerObservers()
    }

    deinit {
        if let engine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        inputContinuation.finish()
        amplitudeContinuation.finish()
    }

    public var inputAudio: AsyncStream<Data> {
        inputStream
    }

    public var amplitude: AsyncStream<Float> {
        amplitudeStream
    }

    public func start() async throws {
        guard try await requestMicrophonePermission() else {
            throw AudioServiceError.microphonePermissionDenied
        }
        try stateQueue.sync {
            try startLocked()
        }
    }

    public func stop() async {
        stateQueue.sync {
            teardownLocked()
            needsEngineRebuild = false
            resumeAfterInterruption = false
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    public func pause() async {
        stateQueue.sync {
            pauseForSystemLocked()
            resumeAfterInterruption = false
        }
    }

    public func resume() async {
        stateQueue.sync {
            try? resumeLocked()
        }
    }

    public func setMuted(_ muted: Bool) async {
        stateQueue.sync {
            self.muted = muted
        }
    }

    public func enqueuePlayback(_ data: Data) async {
        guard !data.isEmpty else { return }
        stateQueue.sync {
            enqueuePlaybackLocked(data)
        }
    }

    public func finishPlayback() async {
        stateQueue.sync {
            playbackPrimed = true
            schedulePlaybackLocked()
        }
    }

    /// Stops scheduled audio immediately. The queue-specific fast path also
    /// makes this safe when called by a realtime event handler on `stateQueue`.
    public func flushPlayback() {
        if DispatchQueue.getSpecific(key: queueKey) != nil {
            flushPlaybackLocked()
        } else {
            stateQueue.sync {
                flushPlaybackLocked()
            }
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
            try session.setCategory(.playAndRecord, mode: .voiceChat, options: options)
        } catch {
            try session.setCategory(.playAndRecord, mode: .voiceChat, options: fallbackOptions)
        }
        try session.setActive(true)
    }

    private func startLocked() throws {
        if running { return }
        if engine != nil {
            if needsEngineRebuild {
                teardownLocked()
                needsEngineRebuild = false
            } else {
                try resumeLocked()
                return
            }
        }

        try configureSession()
        let newEngine = AVAudioEngine()
        let input = newEngine.inputNode
        let hardwareFormat = input.outputFormat(forBus: 0)
        guard hardwareFormat.sampleRate > 0, hardwareFormat.channelCount > 0 else {
            throw AudioServiceError.operationFailed("The microphone format is unavailable")
        }
        try input.setVoiceProcessingEnabled(true)
        guard let newConverter = AVAudioConverter(from: hardwareFormat, to: targetFormat) else {
            throw AudioServiceError.operationFailed("The audio converter could not be created")
        }
        let newPlayerNode = AVAudioPlayerNode()
        newEngine.attach(newPlayerNode)
        try newEngine.connect(newPlayerNode, to: newEngine.mainMixerNode, format: targetFormat)

        engine = newEngine
        playerNode = newPlayerNode
        converter = newConverter
        pendingInput.removeAll()
        pendingPlayback.removeAll()
        trailingPlaybackByte.removeAll()
        playbackRing.flush()
        playbackPrimed = false
        metering.reset()

        input.installTap(onBus: 0, bufferSize: 1_024, format: hardwareFormat) { [weak self] buffer, _ in
            self?.capture(buffer)
        }
        newEngine.prepare()
        do {
            try newEngine.start()
            startPlayerLocked()
            running = true
            needsEngineRebuild = false
        } catch {
            teardownLocked()
            throw error
        }
    }

    private func resumeLocked() throws {
        guard engine != nil else { return }
        if needsEngineRebuild {
            teardownLocked()
            needsEngineRebuild = false
            try startLocked()
            return
        }
        guard !running else { return }
        try engine?.start()
        startPlayerLocked()
        running = true
    }

    private func pauseForSystemLocked() {
        guard engine != nil else { return }
        engine?.pause()
        playerNode?.pause()
        running = false
    }

    private func teardownLocked() {
        running = false
        if let engine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        engine = nil
        playerNode = nil
        converter = nil
        pendingInput.removeAll()
        pendingPlayback.removeAll()
        trailingPlaybackByte.removeAll()
        playbackRing.flush()
        playbackPrimed = false
    }

    private func startPlayerLocked() {
        guard let playerNode else { return }
        // play() is the iOS 26 SDK-compatible entry point. It remains available
        // on newer systems and avoids requiring an iOS 27 SDK symbol in this target.
        playerNode.play()
    }

    private func capture(_ buffer: AVAudioPCMBuffer) {
        guard let snapshot = CapturedAudio(buffer) else { return }
        stateQueue.async {
            self.processCaptured(snapshot)
        }
    }

    private func processCaptured(_ snapshot: CapturedAudio) {
        guard let converter, let inputBuffer = snapshot.makeBuffer() else { return }
        let inputRate = snapshot.format.sampleRate
        let estimatedFrames = Int(Double(inputBuffer.frameLength) * Self.targetSampleRate / inputRate) + 1_024
        guard let output = AVAudioPCMBuffer(
            pcmFormat: targetFormat,
            frameCapacity: AVAudioFrameCount(max(1_024, estimatedFrames))
        ) else { return }

        var inputProvided = false
        var conversionError: NSError?
        let status = converter.convert(to: output, error: &conversionError) { _, inputStatus in
            if inputProvided {
                inputStatus.pointee = .noDataNow
                return nil
            }
            inputProvided = true
            inputStatus.pointee = .haveData
            return inputBuffer
        }
        if conversionError != nil || status == .error { return }
        let outputBuffers = UnsafeMutableAudioBufferListPointer(output.mutableAudioBufferList)
        guard output.frameLength > 0,
              let firstBuffer = outputBuffers.first,
              let source = firstBuffer.mData else { return }
        let bytesPerFrame = Int(targetFormat.streamDescription.pointee.mBytesPerFrame)
        let byteCount = Int(output.frameLength) * bytesPerFrame
        guard byteCount > 0, byteCount % 2 == 0 else { return }
        let converted = Data(bytes: source, count: byteCount)

        _ = metering.append(pcm16Data: converted)
        amplitudeContinuation.yield(metering.amplitude)
        pendingInput.append(converted)
        let chunkBytes = Self.inputChunkFrames * 2
        while pendingInput.count >= chunkBytes {
            let chunk = pendingInput.subdata(in: 0..<chunkBytes)
            pendingInput.removeFirst(chunkBytes)
            if !muted { inputContinuation.yield(chunk) }
        }
    }

    private func enqueuePlaybackLocked(_ data: Data) {
        if !trailingPlaybackByte.isEmpty {
            var combined = trailingPlaybackByte
            combined.append(data)
            pendingPlayback.append(combined)
            trailingPlaybackByte.removeAll()
        } else {
            pendingPlayback.append(data)
        }
        let completeCount = pendingPlayback.count / 2 * 2
        if completeCount < pendingPlayback.count {
            trailingPlaybackByte = pendingPlayback.suffix(1)
            pendingPlayback = pendingPlayback.prefix(completeCount)
        }
        guard !pendingPlayback.isEmpty else { return }
        playbackRing.write(pendingPlayback)
        pendingPlayback.removeAll()
        schedulePlaybackLocked()
    }

    private func schedulePlaybackLocked() {
        guard let playerNode else { return }
        if !playbackPrimed, playbackRing.bufferedFrameCount >= Self.playbackPrimeFrames {
            playbackPrimed = true
        }
        guard playbackPrimed else { return }
        while !playbackRing.isEmpty {
            let count = min(Self.inputChunkFrames, playbackRing.bufferedFrameCount)
            let samples = playbackRing.read(frameCount: count)
            guard let buffer = makePlaybackBuffer(samples) else {
                playbackRing.flush()
                playbackPrimed = false
                return
            }
            playerNode.scheduleBuffer(buffer, at: nil, options: []) {}
        }
    }

    private func makePlaybackBuffer(_ samples: [Int16]) -> AVAudioPCMBuffer? {
        guard let buffer = AVAudioPCMBuffer(
            pcmFormat: targetFormat,
            frameCapacity: AVAudioFrameCount(max(1, samples.count))
        ) else { return nil }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        let buffers = UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList)
        guard !samples.isEmpty, let destination = buffers.first?.mData else {
            return nil
        }
        samples.withUnsafeBufferPointer { pointer in
            memcpy(destination, pointer.baseAddress, samples.count * MemoryLayout<Int16>.size)
        }
        return buffer
    }

    private func flushPlaybackLocked() {
        playbackRing.flush()
        pendingPlayback.removeAll()
        trailingPlaybackByte.removeAll()
        playbackPrimed = false
        playerNode?.stop()
        startPlayerLocked()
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
            resumeAfterInterruption = running
            pauseForSystemLocked()
        } else if type == AVAudioSession.InterruptionType.ended.rawValue {
            let shouldResume = optionsRawValue & AVAudioSession.InterruptionOptions.shouldResume.rawValue != 0
            if shouldResume, resumeAfterInterruption {
                resumeAfterInterruption = false
                try? resumeLocked()
            } else {
                resumeAfterInterruption = false
            }
        }
    }

    private func handleRouteChange() {
        guard engine != nil else { return }
        resumeAfterInterruption = running
        pauseForSystemLocked()
        // A route can change the hardware format. Rebuild on the next explicit
        // resume rather than continuing with a stale converter or tap format.
        needsEngineRebuild = true
    }

    private struct AudioFormatSnapshot: Sendable {
        let commonFormat: AVAudioCommonFormat
        let sampleRate: Double
        let channels: UInt32
        let interleaved: Bool

        func makeFormat() -> AVAudioFormat? {
            AVAudioFormat(
                commonFormat: commonFormat,
                sampleRate: sampleRate,
                channels: channels,
                interleaved: interleaved
            )
        }
    }

    private struct CapturedAudio: Sendable {
        let data: Data
        let frameLength: Int
        let bufferSizes: [Int]
        let format: AudioFormatSnapshot

        init?(_ buffer: AVAudioPCMBuffer) {
            let sourceFormat = buffer.format
            self.format = AudioFormatSnapshot(
                commonFormat: sourceFormat.commonFormat,
                sampleRate: sourceFormat.sampleRate,
                channels: sourceFormat.channelCount,
                interleaved: sourceFormat.isInterleaved
            )
            self.frameLength = Int(buffer.frameLength)
            var copied = Data()
            var sizes: [Int] = []
            let buffers = UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList)
            for audioBuffer in buffers {
                guard let source = audioBuffer.mData else { return nil }
                let count = Int(audioBuffer.mDataByteSize)
                copied.append(Data(bytes: source, count: count))
                sizes.append(count)
            }
            self.data = copied
            self.bufferSizes = sizes
        }

        func makeBuffer() -> AVAudioPCMBuffer? {
            guard let format = format.makeFormat(),
                  let buffer = AVAudioPCMBuffer(
                    pcmFormat: format,
                    frameCapacity: AVAudioFrameCount(max(1, frameLength))
                  ) else {
                return nil
            }
            buffer.frameLength = AVAudioFrameCount(frameLength)
            let buffers = UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList)
            var offset = 0
            for index in 0..<bufferSizes.count {
                guard index < buffers.count, offset + bufferSizes[index] <= data.count,
                      let destination = buffers[index].mData else { return nil }
                let count = bufferSizes[index]
                if count > 0 {
                    data.withUnsafeBytes { raw in
                        memcpy(destination, raw.baseAddress!.advanced(by: offset), count)
                    }
                }
                offset += count
            }
            return buffer
        }
    }
}
#endif
