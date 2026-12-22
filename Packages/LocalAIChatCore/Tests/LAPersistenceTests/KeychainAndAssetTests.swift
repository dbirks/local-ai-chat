import Foundation
import Testing
import LACModels
import LAPersistence

@Test func inMemorySecretsRoundTripAndAreIsolatedByServer() async throws {
    let store = InMemorySecretsStore()
    let firstServer = UUID()
    let secondServer = UUID()
    let secrets = ServerSecrets(
        apiKey: "secret-key",
        customHeaders: [HTTPHeaderPair(name: "X-Test", value: "secret-header")],
        tlsPins: [
            "example.com": TLSPinRecord(
                host: "example.com",
                port: 443,
                fingerprintSHA256: "AA==",
                target: .leafSPKI,
                pinnedAt: Date(timeIntervalSince1970: 1)
            )
        ]
    )

    #expect(try await store.loadSecrets(for: firstServer) == ServerSecrets())
    try await store.saveSecrets(secrets, for: firstServer)
    #expect(try await store.loadSecrets(for: firstServer) == secrets)
    #expect(try await store.loadSecrets(for: secondServer) == ServerSecrets())

    try await store.deleteSecrets(for: firstServer)
    #expect(try await store.loadSecrets(for: firstServer) == ServerSecrets())
    // Deletion is idempotent.
    try await store.deleteSecrets(for: firstServer)
}

@Test func assetStoreRoundTripsBinaryDataAndOverwritesAtomically() async throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("AssetStoreTests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try AssetStore(directory: directory)

    let original = Data([0, 1, 2, 127, 128, 255])
    let url = try await store.saveAsset(original, assetID: "generated-image.png")
    #expect(url.deletingLastPathComponent().standardizedFileURL == directory.standardizedFileURL)
    #expect(try await store.loadAsset(assetID: "generated-image.png") == original)
    #expect(await store.existingAssetURL(for: "generated-image.png") == url)
    #expect(await store.containsAsset(assetID: "generated-image.png"))

    let replacement = Data("replacement".utf8)
    _ = try await store.saveAsset(assetID: "generated-image.png", data: replacement)
    #expect(try await store.load(assetID: "generated-image.png") == replacement)

    try await store.deleteAsset(assetID: "generated-image.png")
    #expect(await store.existingAssetURL(for: "generated-image.png") == nil)
    #expect(await store.containsAsset(assetID: "generated-image.png") == false)
    // Removing a missing asset is also safe.
    try await store.deleteAsset(assetID: "generated-image.png")
}

@Test func assetStoreRejectsPathTraversalAndMissingAssets() async throws {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("AssetStoreValidation-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = try AssetStore(directory: directory)

    for invalidID in ["", ".", "..", "../escape", "folder/file", "folder\\file"] {
        var didThrow = false
        do {
            _ = try await store.saveAsset(Data([1]), assetID: invalidID)
        } catch {
            didThrow = true
            #expect(error is AssetStoreError)
        }
        #expect(didThrow)
    }

    do {
        _ = try await store.loadAsset(assetID: "missing")
        #expect(Bool(false))
    } catch {
        #expect(error as? AssetStoreError == .assetNotFound("missing"))
    }
}
