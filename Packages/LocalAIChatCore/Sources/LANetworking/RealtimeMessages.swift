import Foundation

/// The two wire shapes used by OpenAI-compatible realtime servers.
public enum RealtimeProtocolProfile: String, CaseIterable, Equatable, Sendable {
    case ga
    case legacyBeta
}

/// Text is used for JSON control messages; data is used for binary PCM frames.
public enum WebSocketMessage: Equatable, Sendable {
    case text(String)
    case data(Data)
}

/// A small transport seam keeps the realtime state machine deterministic in
/// tests. Implementations must allow `receive()` to be interrupted by `close()`.
public protocol WebSocketTransport: Sendable {
    func send(_ message: WebSocketMessage) async throws
    func receive() async throws -> WebSocketMessage
    func close() async
}

public enum RealtimeEvent: Equatable, Sendable {
    case connected
    case sessionReady
    case userSpeechStarted
    case userTranscriptDelta(String)
    case assistantTranscriptDelta(String)
    case assistantAudioDelta(Data)
    case responseCompleted
    case error(String)
    case disconnected
}

/// Constructors for the client-to-server messages. Keeping these pure makes the
/// GA and legacy payload contracts straightforward to test without a socket.
public enum RealtimeMessages: Sendable {
    public static func sessionUpdateObject(
        profile: RealtimeProtocolProfile = .ga,
        voice: String = "alloy"
    ) -> [String: Any] {
        switch profile {
        case .ga:
            return [
                "type": "session.update",
                "session": [
                    "type": "realtime",
                    "audio": [
                        "input": [
                            "format": ["type": "audio/pcm", "rate": 24_000],
                            "turn_detection": serverVAD,
                            "transcription": ["model": "gpt-realtime-whisper"]
                        ],
                        "output": [
                            "format": ["type": "audio/pcm", "rate": 24_000],
                            "voice": voice
                        ]
                    ]
                ]
            ]
        case .legacyBeta:
            return [
                "type": "session.update",
                "session": [
                    "voice": voice,
                    "input_audio_format": "pcm16",
                    "output_audio_format": "pcm16",
                    "input_audio_transcription": ["model": "whisper-1"],
                    "turn_detection": serverVAD
                ]
            ]
        }
    }

    public static func sessionUpdate(
        profile: RealtimeProtocolProfile = .ga,
        voice: String = "alloy"
    ) -> [String: Any] {
        sessionUpdateObject(profile: profile, voice: voice)
    }

    public static func sessionUpdateJSON(
        profile: RealtimeProtocolProfile = .ga,
        voice: String = "alloy"
    ) throws -> String {
        try jsonString(sessionUpdateObject(profile: profile, voice: voice))
    }

    public static func appendAudioObject(pcm16Data: Data) -> [String: Any] {
        [
            "type": "input_audio_buffer.append",
            "audio": pcm16Data.base64EncodedString()
        ]
    }

    public static func appendAudio(pcm16Data: Data) -> [String: Any] {
        appendAudioObject(pcm16Data: pcm16Data)
    }

    public static func appendAudioJSON(pcm16Data: Data) throws -> String {
        try jsonString(appendAudioObject(pcm16Data: pcm16Data))
    }

    public static func cancelResponseObject() -> [String: Any] {
        ["type": "response.cancel"]
    }

    public static func cancelResponseJSON() -> String {
        #"{"type":"response.cancel"}"#
    }

    public static func isPCM16SampleAligned(_ data: Data) -> Bool {
        data.count.isMultiple(of: 2)
    }

    private static var serverVAD: [String: Any] {
        [
            "type": "server_vad",
            "threshold": 0.5,
            "prefix_padding_ms": 300,
            "silence_duration_ms": 500,
            "interrupt_response": true
        ]
    }

    private static func jsonString(_ object: [String: Any]) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        return String(decoding: data, as: UTF8.self)
    }
}
