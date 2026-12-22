import Foundation
import LACModels
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Actor-isolated, per-modality health. A missing entry means unknown; callers
/// must not interpret it as a successful probe.
public actor EndpointHealthMonitor {
    private var health: [FeatureModality: ModalityHealth] = [:]

    public init() {}

    public var healthSnapshot: [FeatureModality: ModalityHealth] {
        health
    }

    public func recordSuccess(_ modality: FeatureModality) {
        health[modality] = .available
    }

    public func recordSuccess(for modality: FeatureModality) {
        recordSuccess(modality)
    }

    public func recordFailure(
        _ modality: FeatureModality,
        message: String,
        since: Date = Date()
    ) {
        health[modality] = .degraded(message: message, since: since)
    }

    public func recordFailure(
        for modality: FeatureModality,
        message: String,
        since: Date = Date()
    ) {
        recordFailure(modality, message: message, since: since)
    }

    public func recordFailure(
        _ modality: FeatureModality,
        statusCode: Int,
        message: String? = nil,
        since: Date = Date()
    ) {
        let fallback: String
        if statusCode == 404 {
            fallback = "Endpoint not found (404)"
        } else if statusCode >= 500 {
            fallback = "Server error (\(statusCode))"
        } else {
            fallback = "Request failed (\(statusCode))"
        }
        recordFailure(modality, message: message ?? fallback, since: since)
    }

    public func recordFailure(
        _ modality: FeatureModality,
        error: Error,
        since: Date = Date()
    ) {
        let message: String
        if let urlError = error as? URLError, urlError.code == .timedOut {
            message = "Request timed out"
        } else if let networkError = error as? NetworkError {
            message = String(describing: networkError)
        } else {
            message = error.localizedDescription
        }
        recordFailure(modality, message: message, since: since)
    }

    public func snapshot(
        models: [ResolvedModel],
        defaults: ModalityDefaults = ModalityDefaults()
    ) -> ServerCapabilitiesSnapshot {
        ServerCapabilitiesSnapshot(
            models: models,
            modalityDefaults: defaults,
            health: health
        )
    }

    /// Convenience for discovery results that have not yet been wrapped in
    /// user customizations.
    public func snapshot(
        models: [ModelDescriptor],
        defaults: ModalityDefaults
    ) -> ServerCapabilitiesSnapshot {
        ServerCapabilitiesSnapshot(
            models: models.map { ResolvedModel(descriptor: $0) },
            modalityDefaults: defaults,
            health: health
        )
    }
}
