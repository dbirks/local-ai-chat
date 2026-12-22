import Foundation

public struct WAVHeader: Equatable, Sendable {
    public let sampleRate: Int
    public let channels: Int
    public let bitsPerSample: Int
    public let byteRate: Int
    public let blockAlign: Int
    public let dataOffset: Int
    public let dataLength: Int

    public init(
        sampleRate: Int,
        channels: Int = 1,
        bitsPerSample: Int = 16,
        byteRate: Int? = nil,
        blockAlign: Int? = nil,
        dataOffset: Int = 44,
        dataLength: Int
    ) {
        self.sampleRate = sampleRate
        self.channels = channels
        self.bitsPerSample = bitsPerSample
        self.byteRate = byteRate ?? sampleRate * channels * (bitsPerSample / 8)
        self.blockAlign = blockAlign ?? channels * (bitsPerSample / 8)
        self.dataOffset = dataOffset
        self.dataLength = dataLength
    }
}

public enum WAVEncodingError: Error, Equatable, Sendable {
    case invalidSampleRate
    case invalidPCMByteCount
    case invalidRIFF
    case truncatedHeader
    case unsupportedFormat
    case invalidChunk
}

/// Minimal, allocation-conscious RIFF/WAVE PCM16 encoder and validator.
public enum WAVEncoder {
    public static func encode(pcm: Data, sampleRate: Double) throws -> Data {
        let rate = try validatedSampleRate(sampleRate)
        guard pcm.count % 2 == 0 else { throw WAVEncodingError.invalidPCMByteCount }
        guard pcm.count <= Int(UInt32.max) - 36 else { throw WAVEncodingError.invalidChunk }

        var result = Data()
        result.reserveCapacity(44 + pcm.count)
        result.append(contentsOf: Array("RIFF".utf8))
        appendUInt32(UInt32(36 + pcm.count), to: &result)
        result.append(contentsOf: Array("WAVE".utf8))
        result.append(contentsOf: Array("fmt ".utf8))
        appendUInt32(16, to: &result) // PCM fmt chunk size
        appendUInt16(1, to: &result)  // linear PCM
        appendUInt16(1, to: &result)  // mono
        appendUInt32(rate, to: &result)
        appendUInt32(rate * 2, to: &result)
        appendUInt16(2, to: &result)  // block align
        appendUInt16(16, to: &result)
        result.append(contentsOf: Array("data".utf8))
        appendUInt32(UInt32(pcm.count), to: &result)
        result.append(pcm)
        return result
    }

    public static func encode(pcm: Data, sampleRate: Int) throws -> Data {
        try encode(pcm: pcm, sampleRate: Double(sampleRate))
    }

    public static func encode(pcmData: Data, sampleRate: Int) throws -> Data {
        try encode(pcm: pcmData, sampleRate: sampleRate)
    }

    public static func encode(samples: [Int16], sampleRate: Int) throws -> Data {
        var pcm = Data()
        pcm.reserveCapacity(samples.count * 2)
        for sample in samples {
            let bits = UInt16(bitPattern: sample)
            pcm.append(UInt8(bits & 0xff))
            pcm.append(UInt8((bits >> 8) & 0xff))
        }
        return try encode(pcm: pcm, sampleRate: sampleRate)
    }

    /// Validates a RIFF/WAVE file and returns the location of its PCM payload.
    /// Extra RIFF chunks are accepted, but malformed sizes and non-PCM16 mono
    /// formats are rejected rather than being passed to a speech backend.
    public static func decodeHeader(_ data: Data) throws -> WAVHeader {
        let bytes = [UInt8](data)
        guard bytes.count >= 12 else { throw WAVEncodingError.truncatedHeader }
        guard chunkID(bytes, at: 0) == "RIFF", chunkID(bytes, at: 8) == "WAVE" else {
            throw WAVEncodingError.invalidRIFF
        }
        let riffEnd = Int(readUInt32(bytes, at: 4)) + 8
        guard riffEnd >= 12, riffEnd == bytes.count else {
            throw WAVEncodingError.invalidChunk
        }

        var format: (rate: Int, channels: Int, bits: Int, byteRate: Int, align: Int)?
        var payload: (offset: Int, length: Int)?
        var offset = 12
        while offset + 8 <= riffEnd {
            let id = chunkID(bytes, at: offset)
            let length = Int(readUInt32(bytes, at: offset + 4))
            let payloadStart = offset + 8
            guard length >= 0, payloadStart <= riffEnd - length else {
                throw WAVEncodingError.truncatedHeader
            }
            let payloadEnd = payloadStart + length
            if id == "fmt " {
                guard length >= 16 else { throw WAVEncodingError.truncatedHeader }
                let encoding = readUInt16(bytes, at: payloadStart)
                let channels = readUInt16(bytes, at: payloadStart + 2)
                let rate = Int(readUInt32(bytes, at: payloadStart + 4))
                let byteRate = Int(readUInt32(bytes, at: payloadStart + 8))
                let align = readUInt16(bytes, at: payloadStart + 12)
                let bits = readUInt16(bytes, at: payloadStart + 14)
                guard encoding == 1 else { throw WAVEncodingError.unsupportedFormat }
                format = (rate, channels, bits, byteRate, align)
            } else if id == "data" {
                payload = (payloadStart, length)
            }
            offset = payloadEnd + (length % 2)
        }

        guard let format, let payload else { throw WAVEncodingError.truncatedHeader }
        guard format.rate > 0, format.channels == 1, format.bits == 16,
              format.align == 2, format.byteRate == format.rate * 2,
              payload.length % 2 == 0 else {
            throw WAVEncodingError.unsupportedFormat
        }
        return WAVHeader(
            sampleRate: format.rate,
            channels: format.channels,
            bitsPerSample: format.bits,
            byteRate: format.byteRate,
            blockAlign: format.align,
            dataOffset: payload.offset,
            dataLength: payload.length
        )
    }

    public static func validate(_ data: Data) throws -> WAVHeader {
        try decodeHeader(data)
    }

    public static func pcmData(from data: Data) throws -> Data {
        let header = try decodeHeader(data)
        let bytes = [UInt8](data)
        return Data(bytes[header.dataOffset..<(header.dataOffset + header.dataLength)])
    }

    private static func validatedSampleRate(_ sampleRate: Double) throws -> UInt32 {
        guard sampleRate.isFinite, sampleRate > 0, sampleRate.rounded() == sampleRate,
              sampleRate <= Double(UInt32.max / 2) else {
            throw WAVEncodingError.invalidSampleRate
        }
        return UInt32(sampleRate)
    }

    private static func chunkID(_ bytes: [UInt8], at offset: Int) -> String {
        String(decoding: bytes[offset..<(offset + 4)], as: UTF8.self)
    }

    private static func readUInt16(_ bytes: [UInt8], at offset: Int) -> Int {
        Int(bytes[offset]) | (Int(bytes[offset + 1]) << 8)
    }

    private static func readUInt32(_ bytes: [UInt8], at offset: Int) -> UInt32 {
        UInt32(bytes[offset])
            | (UInt32(bytes[offset + 1]) << 8)
            | (UInt32(bytes[offset + 2]) << 16)
            | (UInt32(bytes[offset + 3]) << 24)
    }

    private static func appendUInt16(_ value: UInt16, to data: inout Data) {
        data.append(UInt8(value & 0xff))
        data.append(UInt8((value >> 8) & 0xff))
    }

    private static func appendUInt32(_ value: UInt32, to data: inout Data) {
        data.append(UInt8(value & 0xff))
        data.append(UInt8((value >> 8) & 0xff))
        data.append(UInt8((value >> 16) & 0xff))
        data.append(UInt8((value >> 24) & 0xff))
    }
}
