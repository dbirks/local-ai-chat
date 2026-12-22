#if canImport(Security)
import Foundation
import Security

#if canImport(CryptoKit)
import CryptoKit
#endif

/// URLSession delegate for one exact host and port. It never installs a
/// process-wide trust exception and never accepts a certificate merely because
/// its hostname ends with the configured name.
public final class ServerTrustDelegate: NSObject, URLSessionDelegate, @unchecked Sendable {
    /// Return true only after the user has explicitly approved the displayed
    /// evaluation. Approval of `.unpinned` performs TOFU; approval of `.mismatch`
    /// is an explicit re-trust and replaces the old record.
    public typealias PinDecisionHandler = @Sendable (TLSPinEvaluation) async -> Bool

    public let host: String
    public let port: Int

    private let pinStore: TLSPinStore
    private let decisionHandler: PinDecisionHandler?

    public init(
        host: String,
        port: Int = 443,
        pinStore: TLSPinStore,
        decisionHandler: PinDecisionHandler? = nil
    ) {
        self.host = TLSPinStore.canonicalHost(host)
        self.port = port > 0 ? port : 443
        self.pinStore = pinStore
        self.decisionHandler = decisionHandler
        super.init()
    }

    public func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        let space = challenge.protectionSpace
        guard space.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = space.serverTrust else {
            completionHandler(.performDefaultHandling, nil)
            return
        }

        guard matches(space.host, port: space.port) else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }

        var trustError: CFError?
        if SecTrustEvaluateWithError(trust, &trustError) {
            // A valid CA-signed certificate remains under normal URLSession
            // trust evaluation, including publicly trusted *.ts.net certificates.
            completionHandler(.performDefaultHandling, nil)
            return
        }

        // Do not turn expiration, hostname mismatch, or other policy failures
        // into a self-signed TOFU prompt. -67800 is errSecCertificateUntrusted.
        guard Self.isUntrustedRoot(trustError) else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }

        guard let fingerprint = Self.leafDERFingerprint(trust: trust) else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }
        let subject = Self.leafSubject(trust: trust)
        let credentialBox = CredentialBox(credential: URLCredential(trust: trust))
        let completionBox = CompletionBox(handler: completionHandler)
        let store = pinStore
        let handler = decisionHandler
        let configuredHost = host
        let configuredPort = port

        Task {
            let evaluation = await store.evaluate(
                host: configuredHost,
                port: configuredPort,
                fingerprint: fingerprint,
                subject: subject
            )
            switch evaluation {
            case .matched:
                completionBox.call(.useCredential, credentialBox.credential)
            case .unpinned, .mismatch:
                let approved = await handler?(evaluation) ?? false
                guard approved else {
                    completionBox.call(.cancelAuthenticationChallenge, nil)
                    return
                }
                // This write is reachable only through the explicit decision
                // handler; evaluation itself never overwrites a pin.
                await store.trust(
                    host: configuredHost,
                    port: configuredPort,
                    fingerprint: fingerprint,
                    subject: subject
                )
                completionBox.call(.useCredential, credentialBox.credential)
            }
        }
    }

    /// SHA-256 of the leaf certificate's DER bytes, encoded as base64.
    public static func leafDERFingerprint(trust: SecTrust) -> String? {
        #if canImport(CryptoKit)
        guard let leaf = leafCertificate(trust: trust),
              let der = SecCertificateCopyData(leaf) as? Data else { return nil }
        return Data(CryptoKit.SHA256.hash(data: der)).base64EncodedString()
        #else
        return nil
        #endif
    }

    private static func leafCertificate(trust: SecTrust) -> SecCertificate? {
        guard let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate] else {
            return nil
        }
        return chain.first
    }

    private static func leafSubject(trust: SecTrust) -> String? {
        guard let leaf = leafCertificate(trust: trust) else { return nil }
        return SecCertificateCopySubjectSummary(leaf) as String?
    }

    private func matches(_ challengeHost: String?, port challengePort: Int?) -> Bool {
        guard let challengeHost, !challengeHost.contains("*"), !host.contains("*") else {
            return false
        }
        let effectivePort = challengePort.map { $0 > 0 ? $0 : 443 } ?? 443
        return TLSPinStore.canonicalHost(challengeHost) == host && effectivePort == port
    }

    private static func isUntrustedRoot(_ error: CFError?) -> Bool {
        // Security's errSecCertificateUntrusted value. Keeping this check
        // narrow is intentional: an expired or wrong-host certificate must not
        // become trustworthy through the TOFU flow.
        guard let error else { return false }
        return CFErrorGetCode(error) == -67800
    }
}

private final class CompletionBox: @unchecked Sendable {
    typealias Handler = (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    private let handler: Handler

    init(handler: @escaping Handler) {
        self.handler = handler
    }

    func call(_ disposition: URLSession.AuthChallengeDisposition, _ credential: URLCredential?) {
        handler(disposition, credential)
    }
}

private final class CredentialBox: @unchecked Sendable {
    let credential: URLCredential

    init(credential: URLCredential) {
        self.credential = credential
    }
}
#endif
