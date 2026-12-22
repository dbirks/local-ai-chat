import Foundation

/// A fixed-capacity, thread-safe queue of mono 16-bit PCM frames.
///
/// The struct is a lightweight handle to a lock-protected store. Copies therefore
/// refer to the same queue, which lets an audio render closure and a playback
/// queue share a buffer without copying the audio. When full, writing overwrites
/// the oldest frames so a stalled consumer cannot grow the buffer without bound.
public struct PCM16RingBuffer: Sendable {
    public let sampleRate: Double
    public let capacityFrames: Int
    private let storage: Storage

    public init(capacityFrames: Int = 24_000, sampleRate: Double = 24_000) {
        precondition(capacityFrames > 0, "Ring-buffer capacity must be positive")
        precondition(sampleRate.isFinite && sampleRate > 0, "Sample rate must be positive")
        self.capacityFrames = capacityFrames
        self.sampleRate = sampleRate
        self.storage = Storage(capacity: capacityFrames)
    }

    public init(capacity: Int, sampleRate: Double = 24_000) {
        self.init(capacityFrames: capacity, sampleRate: sampleRate)
    }

    /// Appends samples, discarding oldest samples first if the queue is full.
    public func write(_ samples: [Int16]) {
        storage.write(samples)
    }

    /// Appends complete little-endian PCM16 samples. An odd trailing byte is ignored.
    public func write(_ data: Data) {
        storage.write(data)
    }

    /// Removes and returns up to `frameCount` frames, oldest first.
    public func read(frameCount: Int) -> [Int16] {
        storage.read(frameCount: frameCount)
    }

    /// Removes frames and returns them as little-endian PCM16 bytes.
    public func readData(frameCount: Int) -> Data {
        let samples = read(frameCount: frameCount)
        var data = Data()
        data.reserveCapacity(samples.count * 2)
        for sample in samples {
            let bits = UInt16(bitPattern: sample)
            data.append(UInt8(bits & 0xff))
            data.append(UInt8((bits >> 8) & 0xff))
        }
        return data
    }

    /// Drops all queued audio. This is used for immediate barge-in.
    public func flush() {
        storage.flush()
    }

    public var bufferedFrameCount: Int {
        storage.count
    }

    public var bufferedDurationSeconds: Double {
        Double(bufferedFrameCount) / sampleRate
    }

    public var isEmpty: Bool {
        bufferedFrameCount == 0
    }

    private final class Storage: @unchecked Sendable {
        private let lock = NSLock()
        private var frames: [Int16]
        private var readIndex = 0
        private var storedCount = 0
        let capacity: Int

        init(capacity: Int) {
            self.capacity = capacity
            self.frames = Array(repeating: 0, count: capacity)
        }

        var count: Int {
            lock.lock()
            defer { lock.unlock() }
            return storedCount
        }

        func write(_ samples: [Int16]) {
            lock.lock()
            defer { lock.unlock() }
            for sample in samples {
                if storedCount == capacity {
                    readIndex = (readIndex + 1) % capacity
                    storedCount -= 1
                }
                let writeIndex = (readIndex + storedCount) % capacity
                frames[writeIndex] = sample
                storedCount += 1
            }
        }

        func write(_ data: Data) {
            let bytes = [UInt8](data)
            guard bytes.count >= 2 else { return }
            var samples: [Int16] = []
            samples.reserveCapacity(bytes.count / 2)
            for offset in stride(from: 0, to: bytes.count - 1, by: 2) {
                let bits = UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
                samples.append(Int16(bitPattern: bits))
            }
            write(samples)
        }

        func read(frameCount: Int) -> [Int16] {
            lock.lock()
            defer { lock.unlock() }
            guard frameCount > 0, storedCount > 0 else { return [] }
            let count = min(frameCount, storedCount)
            var result: [Int16] = []
            result.reserveCapacity(count)
            for index in 0..<count {
                result.append(frames[(readIndex + index) % capacity])
            }
            readIndex = (readIndex + count) % capacity
            storedCount -= count
            if storedCount == 0 { readIndex = 0 }
            return result
        }

        func flush() {
            lock.lock()
            defer { lock.unlock() }
            readIndex = 0
            storedCount = 0
        }
    }
}
