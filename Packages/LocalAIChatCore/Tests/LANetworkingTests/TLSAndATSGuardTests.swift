import Foundation
import Testing
import LACModels
import LANetworking

@Suite("ATS private transport guard")
struct TLSAndATSGuardTests {
    @Test func allowsSecurePublicTransportsAndPrivatePlaintextBoundaries() {
        for url in [
            "https://example.com", "wss://example.com/realtime",
            "https://8.8.8.8", "wss://[2001:db8::1]/socket"
        ] {
            expectAllowed(url)
        }

        let allowedIPv4 = [
            "127.0.0.0", "127.255.255.255", "10.0.0.0", "10.255.255.255",
            "172.16.0.0", "172.31.255.255", "192.168.0.0", "192.168.255.255",
            "100.64.0.0", "100.127.255.255", "169.254.0.0", "169.254.255.255"
        ]
        let rejectedIPv4 = [
            "126.255.255.255", "128.0.0.0", "9.255.255.255", "11.0.0.0",
            "172.15.255.255", "172.32.0.0", "192.167.255.255", "192.169.0.0",
            "100.63.255.255", "100.128.0.0", "169.253.255.255", "169.255.0.0",
            "8.8.8.8", "192.0.2.1"
        ]
        for host in allowedIPv4 { expectHTTP(host, allowed: true) }
        for host in rejectedIPv4 { expectHTTP(host, allowed: false) }

        let allowedIPv6 = [
            "::1", "fc00::", "fdff:ffff:ffff:ffff:ffff:ffff:ffff:ffff",
            "fe80::", "febf:ffff:ffff:ffff:ffff:ffff:ffff:ffff"
        ]
        let rejectedIPv6 = [
            "::", "::2", "fbff:ffff:ffff:ffff:ffff:ffff:ffff:ffff",
            "fe00::", "fe7f:ffff:ffff:ffff:ffff:ffff:ffff:ffff",
            "fec0::", "2001:db8::1", "::ffff:192.168.1.1"
        ]
        for host in allowedIPv6 { expectHTTP(host, allowed: true) }
        for host in rejectedIPv6 { expectHTTP(host, allowed: false) }
    }

    @Test func handlesLocalhostMDNSAndPublicNames() {
        for host in ["localhost", "LOCALHOST.", "printer.local", "PRINTER.LOCAL."] {
            expectHTTP(host, allowed: true)
        }
        for host in ["example.com", "local", ".local", "printer.local.example.com", "localhost.example.com"] {
            expectHTTP(host, allowed: false)
        }
        expectInsecure("ws://example.com/socket")
        expectInsecure("http://100.128.0.1:8080")
    }

    @Test func canonicalizesOriginKeysAndDefaultPorts() {
        #expect(TLSPinStore.canonicalHost(" ExAmple.COM. ") == "example.com")
        #expect(TLSPinStore.originKey(host: "ExAmple.COM.") == "example.com:443")
        #expect(TLSPinStore.originKey(host: "example.com", port: 8443) == "example.com:8443")
        #expect(TLSPinStore.originKey(host: "[::1]", port: 443) == "[::1]:443")
        #expect(TLSPinStore.originKey(for: URL(string: "https://example.com")!) == "example.com:443")
        #expect(TLSPinStore.originKey(for: URL(string: "wss://example.com")!) == "example.com:443")
        #expect(TLSPinStore.originKey(for: URL(string: "http://example.com")!) == "example.com:80")
    }

    @Test func pureEvaluationReportsAllTOFUStates() {
        let pin = TLSPinRecord(
            host: "Example.COM.", port: 443, fingerprintSHA256: "old-pin",
            target: .leafDER, subjectSummary: "example leaf"
        )
        let pins = [TLSPinStore.originKey(host: "example.com", port: 443): pin]
        #expect(TLSPinStore.evaluate(
            host: "EXAMPLE.com", fingerprint: "old-pin", pins: pins
        ) == .matched)
        #expect(TLSPinStore.evaluate(
            host: "example.com", fingerprint: "new-pin", subject: "new leaf", pins: pins
        ) == .mismatch(host: "example.com", port: 443, expected: "old-pin", actual: "new-pin"))
        #expect(TLSPinStore.evaluate(
            host: "other.example", fingerprint: "first-pin", subject: "first leaf", pins: pins
        ) == .unpinned(host: "other.example", port: 443, fingerprint: "first-pin", subject: "first leaf"))
    }

    @Test func actorEvaluationNeverSilentlyOverwritesMismatch() async {
        let store = TLSPinStore()
        await store.trust(host: "homelab.local", port: 8443, fingerprint: "old", subject: "old leaf")
        let mismatch = await store.evaluate(host: "HOMELAB.LOCAL.", port: 8443, fingerprint: "new")
        #expect(mismatch == .mismatch(
            host: "homelab.local", port: 8443, expected: "old", actual: "new"
        ))
        let before = await store.record(host: "homelab.local", port: 8443)
        #expect(before?.fingerprintSHA256 == "old")

        // Replacement is an explicit caller action, not an evaluation side effect.
        await store.trust(host: "homelab.local", port: 8443, fingerprint: "new", subject: "new leaf")
        let after = await store.record(host: "homelab.local", port: 8443)
        #expect(after?.fingerprintSHA256 == "new")
        #expect(after?.subjectSummary == "new leaf")
        #expect(await store.evaluate(host: "homelab.local", port: 8443, fingerprint: "new") == .matched)
    }

    @Test func urlEvaluationUsesSchemeDefaultPort() {
        let pin = TLSPinRecord(host: "example.com", port: 443, fingerprintSHA256: "pin", target: .leafDER)
        let pins = ["example.com:443": pin]
        #expect(TLSPinStore.evaluate(
            url: URL(string: "wss://example.com/socket")!, fingerprint: "pin", pins: pins
        ) == .matched)
    }
}

private func expectAllowed(_ urlString: String) {
    guard let url = URL(string: urlString) else {
        Issue.record("Invalid test URL: \(urlString)")
        return
    }
    do {
        try ATSGuard.validateTransportSecurity(for: url)
    } catch {
        Issue.record("Unexpected rejection for \(urlString): \(error)")
    }
}

private func expectInsecure(_ urlString: String) {
    guard let url = URL(string: urlString) else {
        Issue.record("Invalid test URL: \(urlString)")
        return
    }
    do {
        try ATSGuard.validateTransportSecurity(for: url)
        Issue.record("Expected insecure public host rejection for \(urlString)")
    } catch let error as NetworkError {
        #expect(error == .insecurePublicHost(url.host ?? url.absoluteString))
    } catch {
        Issue.record("Wrong error for \(urlString): \(error)")
    }
}

private func expectHTTP(_ host: String, allowed: Bool) {
    let authority = host.contains(":") ? "[\(host)]" : host
    let url = "http://\(authority)"
    if allowed { expectAllowed(url) } else { expectInsecure(url) }
}
