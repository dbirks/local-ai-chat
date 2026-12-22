import Foundation
#if canImport(UIKit)
import UIKit
#endif

public enum AssetStoreError: Error, Equatable, Sendable {
    case invalidAssetID(String)
    case assetNotFound(String)
}

extension AssetStoreError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .invalidAssetID(let id):
            return "Asset IDs must be non-empty file names without path separators: \(id)"
        case .assetNotFound(let id):
            return "Asset \(id) does not exist"
        }
    }
}

private func defaultAssetDirectory() -> URL {
    if let applicationSupport = FileManager.default.urls(
        for: .applicationSupportDirectory,
        in: .userDomainMask
    ).first {
        return applicationSupport
            .appendingPathComponent("LocalAIChat", isDirectory: true)
            .appendingPathComponent("Assets", isDirectory: true)
    }
    return FileManager.default.temporaryDirectory
        .appendingPathComponent("LocalAIChat", isDirectory: true)
        .appendingPathComponent("Assets", isDirectory: true)
}

private func applyAssetFileProtection(to url: URL) throws {
    #if canImport(UIKit)
    try FileManager.default.setAttributes(
        [
            .fileProtectionKey:
                FileProtectionType.completeFileProtectionUntilFirstUserAuthentication
        ],
        ofItemAtPath: url.path
    )
    #else
    _ = url
    #endif
}

/// Stores binary assets below one app-container directory. Asset IDs are file
/// names, never paths supplied by a remote peer.
public actor AssetStore {
    public nonisolated let directory: URL

    public init(directory: URL? = nil) throws {
        let resolvedDirectory = directory ?? defaultAssetDirectory()
        try FileManager.default.createDirectory(
            at: resolvedDirectory,
            withIntermediateDirectories: true
        )
        try applyAssetFileProtection(to: resolvedDirectory)
        self.directory = resolvedDirectory
    }

    private func url(for assetID: String) throws -> URL {
        guard !assetID.isEmpty,
              assetID != ".",
              assetID != "..",
              !assetID.contains("/"),
              !assetID.contains("\\"),
              !assetID.utf8.contains(0) else {
            throw AssetStoreError.invalidAssetID(assetID)
        }
        return directory.appendingPathComponent(assetID)
    }

    /// Writes atomically so a reader never observes a partially copied image or
    /// attachment. The same API covers generated images, files, and model photos.
    @discardableResult
    public func saveAsset(_ data: Data, assetID: String) async throws -> URL {
        let url = try url(for: assetID)
        try data.write(to: url, options: .atomic)
        try applyAssetFileProtection(to: url)
        return url
    }

    @discardableResult
    public func saveAsset(assetID: String, data: Data) async throws -> URL {
        try await saveAsset(data, assetID: assetID)
    }

    @discardableResult
    public func save(_ data: Data, for assetID: String) async throws -> URL {
        try await saveAsset(data, assetID: assetID)
    }

    @discardableResult
    public func save(data: Data, for assetID: String) async throws -> URL {
        try await saveAsset(data, assetID: assetID)
    }

    public func loadAsset(assetID: String) async throws -> Data {
        let url = try url(for: assetID)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw AssetStoreError.assetNotFound(assetID)
        }
        return try Data(contentsOf: url)
    }

    public func load(assetID: String) async throws -> Data {
        try await loadAsset(assetID: assetID)
    }

    public func assetURL(for assetID: String) async throws -> URL {
        try url(for: assetID)
    }

    public func existingAssetURL(for assetID: String) async -> URL? {
        guard let url = try? url(for: assetID),
              FileManager.default.fileExists(atPath: url.path) else {
            return nil
        }
        return url
    }

    public func containsAsset(assetID: String) async -> Bool {
        let url = await existingAssetURL(for: assetID)
        return url != nil
    }

    public func deleteAsset(assetID: String) async throws {
        let url = try url(for: assetID)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        try FileManager.default.removeItem(at: url)
    }

    public func removeAsset(assetID: String) async throws {
        try await deleteAsset(assetID: assetID)
    }
}
