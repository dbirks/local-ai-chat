import Testing
import Foundation
@testable import LAAudio

@Suite("PCM16 Ring Buffer")
struct PCM16RingBufferTests {
    @Test("Write then read returns samples oldest-first")
    func fifo() {
        let buffer = PCM16RingBuffer(capacity: 8)
        buffer.write([1, 2, 3])
        #expect(buffer.bufferedFrameCount == 3)
        #expect(!buffer.isEmpty)
        #expect(buffer.read(frameCount: 2) == [1, 2])
        #expect(buffer.read(frameCount: 10) == [3])
        #expect(buffer.read(frameCount: 1).isEmpty)
        #expect(buffer.isEmpty)
    }

    @Test("Overflow drops the oldest frames (wrap-around)")
    func wrapAround() {
        let buffer = PCM16RingBuffer(capacity: 4)
        buffer.write([1, 2, 3, 4, 5, 6])
        #expect(buffer.bufferedFrameCount == 4)
        #expect(buffer.read(frameCount: 4) == [3, 4, 5, 6])
    }

    @Test("Little-endian byte round-trip through readData and write(Data)")
    func byteRoundTrip() {
        let buffer = PCM16RingBuffer(capacity: 8)
        let samples: [Int16] = [0, -1, 32_767, -32_768, 258]
        buffer.write(samples)
        let data = buffer.readData(frameCount: samples.count)
        #expect(data == Data([0, 0, 0xFF, 0xFF, 0xFF, 0x7F, 0x00, 0x80, 0x02, 0x01]))
        let reloaded = PCM16RingBuffer(capacity: 8)
        reloaded.write(data)
        #expect(reloaded.read(frameCount: 5) == samples)
    }

    @Test("Odd trailing byte in write(Data) is ignored")
    func oddByteIgnored() {
        let buffer = PCM16RingBuffer(capacity: 8)
        buffer.write(Data([0x01, 0x00, 0xAA]))
        #expect(buffer.bufferedFrameCount == 1)
        #expect(buffer.read(frameCount: 1) == [1])
    }

    @Test("flush() drops all queued audio for barge-in")
    func flush() {
        let buffer = PCM16RingBuffer(capacity: 8)
        buffer.write([1, 2, 3])
        buffer.flush()
        #expect(buffer.bufferedFrameCount == 0)
        #expect(buffer.bufferedDurationSeconds == 0)
        #expect(buffer.read(frameCount: 3).isEmpty)
    }

    @Test("bufferedDurationSeconds reflects sample rate")
    func duration() {
        let buffer = PCM16RingBuffer(capacityFrames: 100, sampleRate: 50)
        buffer.write(Array(repeating: 0, count: 25))
        #expect(abs(buffer.bufferedDurationSeconds - 0.5) < 1e-9)
    }

    @Test("Copies share the same underlying storage")
    func sharedStorage() {
        let buffer = PCM16RingBuffer(capacity: 8)
        var copy = buffer
        copy.write([7, 8])
        #expect(buffer.bufferedFrameCount == 2)
        #expect(buffer.read(frameCount: 2) == [7, 8])
    }
}

@Suite("WAV Encoder")
struct WAVEncoderTests {
    @Test("encode produces a 44-byte canonical RIFF/WAVE header")
    func headerLayout() throws {
        let pcm = Data([0x01, 0x00, 0x02, 0x00])
        let wav = try WAVEncoder.encode(pcm: pcm, sampleRate: 24_000)
        #expect(wav.count == 48)
        let bytes = [UInt8](wav)
        func u32(_ at: Int) -> UInt32 {
            UInt32(bytes[at]) | (UInt32(bytes[at + 1]) << 8)
            | (UInt32(bytes[at + 2]) << 16) | (UInt32(bytes[at + 3]) << 24)
        }
        func str(_ at: Int) -> String { String(decoding: bytes[at..<at + 4], as: UTF8.self) }
        #expect(str(0) == "RIFF")
        #expect(u32(4) == 36 + 4)
        #expect(str(8) == "WAVE")
        #expect(str(12) == "fmt ")
        #expect(u32(16) == 16)
        #expect(bytes[20] == 1 && bytes[21] == 0) // PCM
        #expect(bytes[22] == 1 && bytes[23] == 0) // mono
        #expect(u32(24) == 24_000)
        #expect(u32(28) == 48_000) // byte rate
        #expect(bytes[32] == 2 && bytes[33] == 0) // block align
        #expect(bytes[34] == 16 && bytes[35] == 0) // bits
        #expect(str(36) == "data")
        #expect(u32(40) == 4)
        #expect(Data(bytes[44...]) == pcm)
    }

    @Test("encode/decodeHeader/pcmData round-trips")
    func roundTrip() throws {
        let samples: [Int16] = [0, 100, -100, 32_767]
        let wav = try WAVEncoder.encode(samples: samples, sampleRate: 16_000)
        let header = try WAVEncoder.validate(wav)
        #expect(header.sampleRate == 16_000)
        #expect(header.channels == 1)
        #expect(header.bitsPerSample == 16)
        #expect(header.byteRate == 32_000)
        #expect(header.blockAlign == 2)
        #expect(header.dataOffset == 44)
        #expect(header.dataLength == samples.count * 2)
        let pcm = try WAVEncoder.pcmData(from: wav)
        #expect(pcm.count == samples.count * 2)
        let decoded: [Int16] = stride(from: 0, to: pcm.count, by: 2).map {
            Int16(bitPattern: UInt16(pcm[$0]) | (UInt16(pcm[$0 + 1]) << 8))
        }
        #expect(decoded == samples)
    }

    @Test("Invalid sample rates and odd PCM sizes are rejected")
    func encodeErrors() {
        #expect(throws: WAVEncodingError.invalidSampleRate) {
            _ = try WAVEncoder.encode(pcm: Data([1, 2]), sampleRate: 0)
        }
        #expect(throws: WAVEncodingError.invalidSampleRate) {
            _ = try WAVEncoder.encode(pcm: Data([1, 2]), sampleRate: 1_500.5)
        }
        #expect(throws: WAVEncodingError.invalidPCMByteCount) {
            _ = try WAVEncoder.encode(pcm: Data([1, 2, 3]), sampleRate: 24_000)
        }
    }

    @Test("decodeHeader rejects truncated, non-RIFF and non-PCM16-mono input")
    func decodeErrors() throws {
        #expect(throws: WAVEncodingError.truncatedHeader) {
            _ = try WAVEncoder.decodeHeader(Data([1, 2, 3]))
        }
        #expect(throws: WAVEncodingError.invalidRIFF) {
            _ = try WAVEncoder.decodeHeader(Data("NOTRIFF????WAVE".utf8))
        }
        var wav = try WAVEncoder.encode(pcm: Data([0, 0]), sampleRate: 24_000)
        var bytes = [UInt8](wav)
        bytes[22] = 2 // stereo
        #expect(throws: WAVEncodingError.unsupportedFormat) {
            _ = try WAVEncoder.decodeHeader(Data(bytes))
        }
        bytes = [UInt8](wav)
        bytes[20] = 3 // IEEE float fmt chunk
        #expect(throws: WAVEncodingError.unsupportedFormat) {
            _ = try WAVEncoder.decodeHeader(Data(bytes))
        }
        _ = wav
    }
}

@Suite("Audio Metering")
struct AudioMeteringTests {
    @Test("Silence meters at the silence floor; full scale near 0 dBFS")
    func silenceAndFullScale() {
        #expect(AudioMetering.rmsDBFS(samples: [Int16]()) == AudioMetering.silenceDBFS)
        #expect(AudioMetering.rmsDBFS(samples: [Int16](repeating: 0, count: 16)) == AudioMetering.silenceDBFS)
        let fullScale = AudioMetering.rmsDBFS(samples: [Int16](repeating: 32_767, count: 16))
        #expect(fullScale > -0.01 && fullScale <= 0)
        let halfScale = AudioMetering.rmsDBFS(samples: [Int16](repeating: 16_384, count: 16))
        #expect(abs(halfScale - (-6.02)) < 0.05)
    }

    @Test("Float and PCM16Data metering match the sample-array path")
    func floatAndDataPaths() {
        let samples: [Int16] = [100, -200, 300]
        #expect(AudioMetering.rmsDBFS(samples: [Float](samples.map { Float($0) / 32_768 }))
                == AudioMetering.rmsDBFS(samples: samples))
        var pcm = Data()
        for sample in samples {
            let bits = UInt16(bitPattern: sample)
            pcm.append(UInt8(bits & 0xff))
            pcm.append(UInt8((bits >> 8) & 0xff))
        }
        #expect(AudioMetering.rmsDBFS(pcm16Data: pcm) == AudioMetering.rmsDBFS(samples: samples))
        #expect(AudioMetering.rmsDBFS(pcm16Data: Data([0x01])) == AudioMetering.silenceDBFS)
    }

    @Test("normalizedLevel maps the dBFS floor range to 0...1")
    func normalizedLevel() {
        #expect(AudioMetering.normalizedLevel(dbFS: AudioMetering.silenceDBFS) == 0)
        #expect(AudioMetering.normalizedLevel(dbFS: -60) == 0)
        #expect(AudioMetering.normalizedLevel(dbFS: 0) == 1)
        #expect(abs(AudioMetering.normalizedLevel(dbFS: -30) - 0.5) < 1e-9)
        #expect(AudioMetering.normalizedLevel(dbFS: .nan) == 0)
    }

    @Test("Attack responds faster than release")
    func smoothing() {
        let attack = AudioMetering.smoothedLevel(1.0, previous: 0.0)
        let release = AudioMetering.smoothedLevel(0.0, previous: 1.0)
        #expect(abs(attack - 0.35) < 1e-9)
        #expect(abs(release - 0.92) < 1e-9)
    }

    @Test("28-bar waveform ring keeps only the newest bars")
    func waveformRing() {
        var meter = AudioMetering(barCount: 4)
        for _ in 0..<5 { _ = meter.append(level: 1.0) }
        #expect(meter.bars.count == 4)
        // Amplitude after n unit steps: 1 - 0.65^n; the ring holds steps 2...5.
        let expected: [Double] = [
            1 - Foundation.pow(0.65, 2.0),
            1 - Foundation.pow(0.65, 3.0),
            1 - Foundation.pow(0.65, 4.0),
            1 - Foundation.pow(0.65, 5.0),
        ]
        for (got, want) in zip(meter.bars, expected) {
            #expect(abs(Double(got) - want) < 1e-5)
        }
        var fresh = AudioMetering()
        fresh.append(level: 0.5)
        #expect(fresh.bars.count == 28)
        #expect(abs(Double(fresh.bars[0]) - 0.175) < 1e-6)
        #expect(fresh.bars.dropFirst().allSatisfy { $0 == 0 })
        fresh.reset()
        #expect(fresh.bars.allSatisfy { $0 == 0 })
        #expect(fresh.amplitude == 0)
    }
}

@Suite("Audio State Machines")
struct AudioStateMachineTests {
    @Test("Dictation: idle -> recording -> transcribing -> idle, failure recovers")
    func dictationFlow() {
        var machine = DictationStateMachine()
        #expect(machine.phase == .idle)
        #expect(machine.start() == .recording(elapsed: 0, levels: []))
        #expect(machine.update(elapsed: 1.5, levels: [0.2]) == .recording(elapsed: 1.5, levels: [0.2]))
        #expect(machine.transcribe() == .transcribing)
        #expect(machine.finish() == .idle)
        #expect(machine.fail("network gone") == .failed("network gone"))
        #expect(machine.start() == .recording(elapsed: 0, levels: []))
        machine.reset()
        #expect(machine.phase == .idle)
    }

    @Test("Dictation rejects invalid transitions")
    func dictationGuards() {
        var machine = DictationStateMachine()
        #expect(machine.update(elapsed: 1, levels: []) == nil)
        #expect(machine.transcribe() == nil)
        #expect(machine.finish() == nil)
        machine.start()
        #expect(machine.update(elapsed: -1, levels: []) == nil)
        #expect(machine.update(elapsed: .nan, levels: []) == nil)
        machine.transcribe()
        #expect(machine.transcribe() == nil)
    }

    @Test("ReadAloud: load, play, pause, resume, seek, finish")
    func readAloudFlow() {
        let id = UUID()
        var machine = ReadAloudStateMachine()
        #expect(machine.load(messageID: id) == .loading(messageID: id))
        #expect(machine.play(messageID: id, progress: 0.5, duration: 10)
                == .playing(messageID: id, progress: 0.5, duration: 10))
        #expect(machine.pause() == .paused(messageID: id, progress: 0.5, duration: 10))
        #expect(machine.resume() == .playing(messageID: id, progress: 0.5, duration: 10))
        #expect(machine.seek(to: 2) == .playing(messageID: id, progress: 2, duration: 10))
        #expect(machine.finish() == .idle)
        #expect(machine.load(messageID: id) == .loading(messageID: id))
        #expect(machine.play(messageID: UUID(), progress: 0, duration: 1) == nil)
    }

    @Test("ReadAloud validates progress bounds")
    func readAloudProgressGuards() {
        let id = UUID()
        var machine = ReadAloudStateMachine()
        machine.load(messageID: id)
        #expect(machine.play(messageID: id, progress: -1, duration: 10) == nil)
        #expect(machine.play(messageID: id, progress: 11, duration: 10) == nil)
        #expect(machine.play(messageID: id, progress: .nan, duration: 10) == nil)
        #expect(machine.play(messageID: id, progress: 1, duration: .nan) == nil)
        machine.play(messageID: id, progress: 1, duration: 10)
        #expect(machine.seek(to: -0.5) == nil)
        #expect(machine.seek(to: 0.5) == .playing(messageID: id, progress: 0.5, duration: 10))
    }

    @Test("LiveVoice barge-in flushes playback and cancels generation")
    func liveVoiceBargeIn() {
        var machine = LiveVoiceStateMachine()
        #expect(machine.phase == .connecting)
        #expect(machine.transition(.connected) == .startListening)
        #expect(machine.phase == .listening)
        #expect(machine.transition(.speechStopped) == .none)
        #expect(machine.phase == .thinking)
        #expect(machine.transition(.speaking) == .none)
        #expect(machine.phase == .speaking)
        #expect(machine.userSpeechStarted() == .flushPlaybackAndCancel)
        #expect(machine.phase == .listening)
        // Barge-in while muted also interrupts.
        machine.setMuted(true)
        #expect(machine.phase == .muted)
        #expect(machine.transition(.speechStarted) == .flushPlaybackAndCancel)
        #expect(machine.phase == .listening)
    }

    @Test("LiveVoice mute, pause, resume and end lifecycle")
    func liveVoiceLifecycle() {
        var machine = LiveVoiceStateMachine()
        machine.transition(.connected)
        #expect(machine.transition(.pause) == .pause)
        #expect(machine.phase == .paused)
        #expect(machine.transition(.resume) == .resume)
        #expect(machine.phase == .listening)
        #expect(machine.transition(.end) == .end)
        #expect(machine.phase == .ended)
        #expect(machine.transition(.end) == .none)
        machine.reset()
        #expect(machine.phase == .connecting)
        var failed = LiveVoiceStateMachine()
        #expect(failed.transition(.failed("socket died")) == .end)
        #expect(failed.phase == .failed("socket died"))
    }
}