import Foundation
import LACModels
#if canImport(Observation)
import Observation
#endif

/// The three screens in first-run server setup.
public enum SetupStep: String, Sendable, Equatable {
    case connect
    case found
    case complete
}

/// Draft and connection state for the first-run server setup flow.
/// Secrets stay in this device-local draft and are only written through
/// `PersistenceServicing.saveServerSecrets` when setup is completed.
#if canImport(Observation)
@Observable
#endif
@MainActor
public final class SetupStore {
    public typealias Step = SetupStep

    public var serverName = "homelab"
    public var addressInput = ""
    public var apiKey: String?
    public var customHeaders: [HTTPHeaderPair] = []
    public var trustSelfSignedCert = false
    public var pendingCertChallenge: SelfSignedCertificateChallenge?
    public var isConnecting = false
    public var errorMessage: String?
    public var discoverySummary: DiscoverySummary?
    public var step: SetupStep = .connect
    public private(set) var serverProfile: ServerProfile?

    private let discovery: any DiscoveryServicing
    private let persistence: (any PersistenceServicing)?
    private var acceptedCertChallenge: SelfSignedCertificateChallenge?

    public init(
        discovery: any DiscoveryServicing,
        persistence: (any PersistenceServicing)? = nil
    ) {
        self.discovery = discovery
        self.persistence = persistence
    }

    public convenience init(
        persistence: (any PersistenceServicing)?,
        discovery: any DiscoveryServicing
    ) {
        self.init(discovery: discovery, persistence: persistence)
    }

    /// Restore a persisted profile and device-local draft secrets without probing the network.
    public func configurePersisted(_ profile: ServerProfile?, secrets: ServerSecrets? = nil) {
        serverProfile = profile
        pendingCertChallenge = nil
        acceptedCertChallenge = nil
        errorMessage = nil
        if profile == nil {
            apiKey = nil
            customHeaders = []
            trustSelfSignedCert = false
        } else if let profile, let secrets {
            apiKey = secrets.apiKey
            customHeaders = secrets.customHeaders
            trustSelfSignedCert = false
            if let url = URL(string: profile.baseURLString), let host = url.host {
                let port = url.port ?? (url.scheme?.lowercased() == "http" ? 80 : 443)
                trustSelfSignedCert = secrets.tlsPins.values.contains { pin in
                    pin.host.lowercased() == host.lowercased() && pin.port == port
                }
            }
        } else {
            apiKey = nil
            customHeaders = []
            trustSelfSignedCert = false
        }
        if let profile {
            serverName = profile.name
            addressInput = profile.baseURLString
            step = .complete
        } else {
            step = .connect
        }
    }

    /// Probe the server without changing any persisted state. A certificate
    /// challenge is kept separate from ordinary connection errors so the UI can
    /// offer an explicit fingerprint review.
    public func connect() async {
        await performConnect(preservingChallenge: false)
    }

    private func performConnect(preservingChallenge: Bool) async {
        guard !isConnecting else { return }
        let baseURL = normalizedBaseURL()
        guard !baseURL.isEmpty else {
            errorMessage = "Enter a valid server address."
            step = .connect
            return
        }
        guard !serverName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            errorMessage = "Enter a server name."
            step = .connect
            return
        }

        isConnecting = true
        errorMessage = nil
        if !preservingChallenge {
            pendingCertChallenge = nil
            acceptedCertChallenge = nil
        }
        defer { isConnecting = false }

        do {
            let summary = try await discovery.testConnection(
                baseURL: baseURL,
                apiKey: apiKey?.isEmpty == true ? nil : apiKey,
                headers: customHeaders,
                trustPin: trustSelfSignedCert
            )
            let resolvedBaseURL = summary.baseURLString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? baseURL
                : summary.baseURLString
            var resolvedSummary = summary
            resolvedSummary.baseURLString = resolvedBaseURL
            discoverySummary = resolvedSummary
            addressInput = resolvedBaseURL
            if preservingChallenge { acceptedCertChallenge = pendingCertChallenge }
            pendingCertChallenge = nil
            step = .found
        } catch let challenge as SelfSignedCertificateChallenge {
            pendingCertChallenge = challenge
            acceptedCertChallenge = nil
            errorMessage = "The certificate isn’t trusted. Review its fingerprint before trusting it."
            step = .connect
        } catch {
            errorMessage = error.localizedDescription
            step = .connect
        }
    }

    /// Explicitly trust the reviewed certificate for this origin and retry.
    public func acceptSelfSignedAndRetry() async {
        guard let challenge = pendingCertChallenge else {
            await connect()
            return
        }
        acceptedCertChallenge = challenge
        trustSelfSignedCert = true
        await performConnect(preservingChallenge: true)
    }

    /// Persist non-secret profile metadata and device-local secrets, then mark
    /// onboarding complete. No credential is included in `ServerProfile`.
    public func completeSetup() async {
        guard let persistence else {
            errorMessage = "Persistence is not configured."
            return
        }
        guard step == .found, let summary = discoverySummary else {
            errorMessage = "Connect to a server before starting chat."
            return
        }

        do {
            let profile = ServerProfile(
                name: serverName.trimmingCharacters(in: .whitespacesAndNewlines),
                baseURLString: summary.baseURLString
            )
            serverName = profile.name
            var secrets = (try await persistence.loadServerSecrets()) ?? ServerSecrets()
            secrets.apiKey = apiKey?.isEmpty == true ? nil : apiKey
            secrets.customHeaders = customHeaders
            let reviewedChallenge = acceptedCertChallenge ?? pendingCertChallenge
            if trustSelfSignedCert, let challenge = reviewedChallenge {
                let key = "\(challenge.host):\(challenge.port)"
                secrets.tlsPins[key] = TLSPinRecord(
                    host: challenge.host,
                    port: challenge.port,
                    fingerprintSHA256: challenge.fingerprintSHA256,
                    target: .leafSPKI,
                    subjectSummary: challenge.subjectSummary
                )
            }
            try await persistence.saveServerProfile(profile)
            try await persistence.saveServerSecrets(secrets)
            serverProfile = profile
            step = .complete
            pendingCertChallenge = nil
            acceptedCertChallenge = nil
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func normalizedBaseURL() -> String {
        let trimmed = addressInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let withScheme = trimmed.contains("://") ? trimmed : "https://" + trimmed
        guard let components = URLComponents(string: withScheme),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              components.host != nil,
              components.user == nil,
              components.password == nil,
              components.query == nil,
              components.fragment == nil,
              let url = components.url else {
            return ""
        }
        var normalized = components
        var path = normalized.path
        while path.hasSuffix("/") { path.removeLast() }
        if path.hasSuffix("/v1") { path = String(path.dropLast(3)) }
        while path.hasSuffix("/") { path.removeLast() }
        normalized.path = path
        normalized.query = nil
        normalized.fragment = nil
        return normalized.url?.absoluteString ?? url.absoluteString
    }
}
