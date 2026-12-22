import Foundation

/// RMS metering and a small rolling waveform for dictation and the voice orb.
public struct AudioMetering: Sendable {
    public static let silenceDBFS = -160.0
    public static let defaultFloorDBFS = -60.0

    private let barCount: Int
    private var storage: [Float]
    private var nextIndex = 0
    private var filledCount = 0
    private var smoothedAmplitude: Float = 0

    public init(barCount: Int = 28) {
        precondition(barCount > 0, "Waveform must contain at least one bar")
        self.barCount = barCount
        self.storage = Array(repeating: 0, count: barCount)
    }

    public static func rmsDBFS(samples: [Int16]) -> Double {
        guard !samples.isEmpty else { return silenceDBFS }
        var sum = 0.0
        for sample in samples {
            let value = Double(sample) / 32_768.0
            sum += value * value
        }
        return dbFS(sqrt(sum / Double(samples.count)))
    }

    public static func rmsDBFS(samples: [Float]) -> Double {
        guard !samples.isEmpty else { return silenceDBFS }
        var sum = 0.0
        for sample in samples {
            let value = Double(sample)
            sum += value * value
        }
        return dbFS(sqrt(sum / Double(samples.count)))
    }

    public static func rmsDBFS(pcm16Data data: Data) -> Double {
        let bytes = [UInt8](data)
        guard bytes.count >= 2 else { return silenceDBFS }
        var sum = 0.0
        var count = 0
        for offset in stride(from: 0, to: bytes.count - 1, by: 2) {
            let bits = UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
            let value = Double(Int16(bitPattern: bits)) / 32_768.0
            sum += value * value
            count += 1
        }
        guard count > 0 else { return silenceDBFS }
        return dbFS(sqrt(sum / Double(count)))
    }

    public static func normalizedLevel(dbFS: Double, floorDB: Double = defaultFloorDBFS) -> Double {
        guard dbFS.isFinite else { return 0 }
        let floor = min(floorDB, 0)
        guard floor < 0 else { return dbFS >= 0 ? 1 : 0 }
        return min(1, max(0, (dbFS - floor) / -floor))
    }

    /// Attack responds quickly to new sound; release deliberately decays slowly.
    public static func smoothedLevel(
        _ level: Double,
        previous: Double,
        attack: Double = 0.35,
        release: Double = 0.08
    ) -> Double {
        let target = min(1, max(0, level))
        let old = min(1, max(0, previous))
        let coefficient = target >= old ? attack : release
        let clamped = min(1, max(0, coefficient))
        return old + (target - old) * clamped
    }

    @discardableResult
    public mutating func append(dbFS: Double) -> Float {
        let target = Self.normalizedLevel(dbFS: dbFS)
        smoothedAmplitude = Float(Self.smoothedLevel(target, previous: Double(smoothedAmplitude)))
        push(smoothedAmplitude)
        return smoothedAmplitude
    }

    @discardableResult
    public mutating func append(level: Double) -> Float {
        smoothedAmplitude = Float(Self.smoothedLevel(level, previous: Double(smoothedAmplitude)))
        push(smoothedAmplitude)
        return smoothedAmplitude
    }

    @discardableResult
    public mutating func append(samples: [Int16]) -> Float {
        append(dbFS: Self.rmsDBFS(samples: samples))
    }

    @discardableResult
    public mutating func append(samples: [Float]) -> Float {
        append(dbFS: Self.rmsDBFS(samples: samples))
    }

    @discardableResult
    public mutating func append(pcm16Data data: Data) -> Float {
        append(dbFS: Self.rmsDBFS(pcm16Data: data))
    }

    /// Bars are returned oldest to newest, including zero-valued empty slots.
    public var bars: [Float] {
        guard filledCount > 0 else { return Array(repeating: 0, count: barCount) }
        let oldest = filledCount == barCount ? nextIndex : 0
        return (0..<barCount).map { storage[(oldest + $0) % barCount] }
    }

    public var waveform: [Float] {
        bars
    }

    public var amplitude: Float {
        smoothedAmplitude
    }

    public mutating func reset() {
        storage = Array(repeating: 0, count: barCount)
        nextIndex = 0
        filledCount = 0
        smoothedAmplitude = 0
    }

    private mutating func push(_ value: Float) {
        storage[nextIndex] = min(1, max(0, value))
        nextIndex = (nextIndex + 1) % barCount
        filledCount = min(barCount, filledCount + 1)
    }

    private static func dbFS(_ rms: Double) -> Double {
        guard rms > 0 else { return silenceDBFS }
        return 20 * log10(rms)
    }
}
