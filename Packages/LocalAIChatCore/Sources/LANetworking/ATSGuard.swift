import Foundation

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Runtime counterpart to the app's ATS configuration.
///
/// HTTPS and secure WebSockets are always allowed. Plain HTTP and WebSockets
/// are limited to loopback, private, link-local, and mDNS destinations. In
/// particular, the CGNAT range used by overlay networks is included explicitly;
/// it is not covered by ATS's local-networking exception.
public enum ATSGuard: Sendable {
    public static func validateTransportSecurity(for url: URL) throws {
        guard let scheme = url.scheme?.lowercased(), let host = url.host else {
            throw NetworkError.insecurePublicHost(url.host ?? url.absoluteString)
        }

        switch scheme {
        case "https", "wss":
            return
        case "http", "ws":
            guard isPrivateHost(host) else {
                throw NetworkError.insecurePublicHost(host)
            }
        default:
            // Do not turn an unknown scheme into an implicit transport
            // exception. Callers normally validate URLs before reaching here.
            throw NetworkError.insecurePublicHost(host)
        }
    }

    /// Returns whether plain HTTP/WS may be used for a host literal or mDNS
    /// name. This is public so setup and transport code share one policy.
    public static func isPrivateHost(_ host: String) -> Bool {
        let value = normalizedHost(host)
        if value == "localhost" { return true }
        if value.hasSuffix(".local") && value.count > ".local".count { return true }

        // A scoped IPv6 literal can contain a zone identifier. The zone does
        // not change the address range being authorized.
        let address = value.split(separator: "%", maxSplits: 1, omittingEmptySubsequences: false)
            .first.map(String.init) ?? value

        var ipv4 = in_addr()
        if inet_pton(AF_INET, address, &ipv4) == 1 {
            let bytes = withUnsafePointer(to: &ipv4) { pointer in
                pointer.withMemoryRebound(to: UInt8.self, capacity: 4) { bytes in
                    Array(UnsafeBufferPointer(start: bytes, count: 4))
                }
            }
            return isPrivateIPv4(bytes)
        }

        var ipv6 = in6_addr()
        if inet_pton(AF_INET6, address, &ipv6) == 1 {
            let bytes = withUnsafePointer(to: &ipv6) { pointer in
                pointer.withMemoryRebound(to: UInt8.self, capacity: 16) { bytes in
                    Array(UnsafeBufferPointer(start: bytes, count: 16))
                }
            }
            return isPrivateIPv6(bytes)
        }

        return false
    }

    private static func normalizedHost(_ host: String) -> String {
        var value = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if value.hasPrefix("["), value.hasSuffix("]") {
            value = String(value.dropFirst().dropLast())
        }
        if value.hasSuffix(".") { value.removeLast() }
        return value
    }

    private static func isPrivateIPv4(_ bytes: [UInt8]) -> Bool {
        guard bytes.count == 4 else { return false }
        let first = bytes[0]
        let second = bytes[1]
        return first == 127 ||                 // 127.0.0.0/8
            first == 10 ||                     // 10.0.0.0/8
            (first == 172 && (16...31).contains(second)) || // 172.16.0.0/12
            (first == 192 && second == 168) || // 192.168.0.0/16
            (first == 100 && (64...127).contains(second)) || // 100.64.0.0/10
            (first == 169 && second == 254)    // 169.254.0.0/16
    }

    private static func isPrivateIPv6(_ bytes: [UInt8]) -> Bool {
        guard bytes.count == 16 else { return false }
        if bytes.prefix(15).allSatisfy({ $0 == 0 }) && bytes[15] == 1 {
            return true // ::1/128
        }
        // fc00::/7: the first seven bits are 1111110.
        if (bytes[0] & 0xfe) == 0xfc { return true }
        // fe80::/10: 1111111010 followed by any remaining bits.
        if bytes[0] == 0xfe && (bytes[1] & 0xc0) == 0x80 { return true }
        return false
    }
}
