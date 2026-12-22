import Foundation
import LACModels

/// The result of comparing a presented certificate with the device-local pin
/// store. Evaluation never writes to the store: first trust and re-trust are
/// explicit operations performed by the caller.
public enum TLSPinEvaluation: Equatable, Sendable {
    case matched
    case unpinned(host: String, port: Int, fingerprint: String, subject: String?)
    case mismatch(host: String, port: Int, expected: String, actual: String)
}

/// A host-and-port scoped collection of certificate pins.
///
/// The actor is only a storage boundary. The static evaluation methods are
/// pure Swift and can be used on platforms without the Security framework.
public actor TLSPinStore {
    public typealias Evaluation = TLSPinEvaluation
    public typealias PinEvaluation = TLSPinEvaluation

    private var records: [String: TLSPinRecord]

    public init(pins: [String: TLSPinRecord] = [:]) {
        self.records = Self.normalizedRecords(pins)
    }

    /// Canonical DNS name used in pin keys. Brackets around IPv6 literals are
    /// removed; a single DNS root dot and letter case are insignificant.
    public static func canonicalHost(_ host: String) -> String {
        var value = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if value.hasPrefix("["), value.hasSuffix("]") {
            value = String(value.dropFirst().dropLast())
        }
        if value.hasSuffix(".") { value.removeLast() }
        return value
    }

    /// The dictionary key format is `host:port`, with brackets for IPv6 so the
    /// two colons in an address cannot make the key ambiguous.
    public static func originKey(host: String, port: Int? = nil) -> String {
        let canonical = canonicalHost(host)
        let effectivePort = port.map { $0 > 0 ? $0 : 443 } ?? 443
        if canonical.contains(":") {
            return "[\(canonical)]:\(effectivePort)"
        }
        return "\(canonical):\(effectivePort)"
    }

    public static func originKey(for url: URL) -> String? {
        guard let host = url.host else { return nil }
        let scheme = url.scheme?.lowercased()
        let defaultPort = scheme == "http" || scheme == "ws" ? 80 : 443
        return originKey(host: host, port: url.port ?? defaultPort)
    }

    /// Pure evaluation entry point, useful for tests and for constructing a
    /// pin snapshot without waiting on the actor.
    public static func evaluate(
        host: String,
        port: Int? = nil,
        fingerprint: String,
        subject: String? = nil,
        pins: [String: TLSPinRecord] = [:]
    ) -> TLSPinEvaluation {
        let canonical = canonicalHost(host)
        let effectivePort = port.map { $0 > 0 ? $0 : 443 } ?? 443
        let actual = normalizedFingerprint(fingerprint)
        let normalizedPins = normalizedRecords(pins)
        guard let record = normalizedPins[originKey(host: canonical, port: effectivePort)] else {
            return .unpinned(host: canonical, port: effectivePort, fingerprint: actual, subject: subject)
        }
        let expected = normalizedFingerprint(record.fingerprintSHA256)
        guard expected == actual else {
            return .mismatch(
                host: canonical,
                port: effectivePort,
                expected: expected,
                actual: actual
            )
        }
        return .matched
    }

    public static func evaluate(
        url: URL,
        fingerprint: String,
        subject: String? = nil,
        pins: [String: TLSPinRecord] = [:]
    ) -> TLSPinEvaluation {
        guard let host = url.host else {
            return .unpinned(host: "", port: 443, fingerprint: normalizedFingerprint(fingerprint), subject: subject)
        }
        let scheme = url.scheme?.lowercased()
        let defaultPort = scheme == "http" || scheme == "ws" ? 80 : 443
        return evaluate(
            host: host,
            port: url.port ?? defaultPort,
            fingerprint: fingerprint,
            subject: subject,
            pins: pins
        )
    }

    public func evaluate(
        host: String,
        port: Int? = nil,
        fingerprint: String,
        subject: String? = nil
    ) -> TLSPinEvaluation {
        Self.evaluate(host: host, port: port, fingerprint: fingerprint, subject: subject, pins: records)
    }

    public func evaluate(
        url: URL,
        fingerprint: String,
        subject: String? = nil
    ) -> TLSPinEvaluation {
        Self.evaluate(url: url, fingerprint: fingerprint, subject: subject, pins: records)
    }

    /// Explicitly stores or replaces a pin. This is the only mutating operation
    /// that can replace an existing fingerprint; evaluation itself is read-only.
    public func setPin(_ record: TLSPinRecord) {
        let host = Self.canonicalHost(record.host)
        let port = record.port > 0 ? record.port : 443
        var normalized = record
        normalized.host = host
        normalized.port = port
        records[Self.originKey(host: host, port: port)] = normalized
    }

    @discardableResult
    public func trust(
        host: String,
        port: Int? = nil,
        fingerprint: String,
        subject: String? = nil,
        target: TLSPinTarget = .leafDER,
        pinnedAt: Date = Date()
    ) -> TLSPinRecord {
        let record = TLSPinRecord(
            host: Self.canonicalHost(host),
            port: port.map { $0 > 0 ? $0 : 443 } ?? 443,
            fingerprintSHA256: Self.normalizedFingerprint(fingerprint),
            target: target,
            pinnedAt: pinnedAt,
            subjectSummary: subject
        )
        setPin(record)
        return record
    }

    public func remove(host: String, port: Int? = nil) {
        records.removeValue(forKey: Self.originKey(host: host, port: port))
    }

    public func record(host: String, port: Int? = nil) -> TLSPinRecord? {
        records[Self.originKey(host: host, port: port)]
    }

    public func snapshot() -> [String: TLSPinRecord] {
        records
    }

    private static func normalizedFingerprint(_ fingerprint: String) -> String {
        fingerprint.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func normalizedRecords(_ pins: [String: TLSPinRecord]) -> [String: TLSPinRecord] {
        var result: [String: TLSPinRecord] = [:]
        for (key, record) in pins {
            let host = record.host.isEmpty ? host(fromOriginKey: key) : record.host
            let port = record.port > 0 ? record.port : port(fromOriginKey: key) ?? 443
            var normalized = record
            normalized.host = canonicalHost(host)
            normalized.port = port
            result[originKey(host: host, port: port)] = normalized
        }
        return result
    }

    private static func host(fromOriginKey key: String) -> String {
        if key.hasPrefix("["), let closing = key.firstIndex(of: "]") {
            return String(key[key.index(after: key.startIndex)..<closing])
        }
        guard let separator = key.lastIndex(of: ":") else { return key }
        return String(key[..<separator])
    }

    private static func port(fromOriginKey key: String) -> Int? {
        if key.hasPrefix("["), let closing = key.firstIndex(of: "]"),
           closing < key.index(before: key.endIndex), key[key.index(after: closing)] == ":" {
            return Int(key[key.index(after: key.index(after: closing))...])
        }
        guard let separator = key.lastIndex(of: ":") else { return nil }
        return Int(key[key.index(after: separator)...])
    }
}

public typealias TLSPinStoreEvaluation = TLSPinEvaluation
