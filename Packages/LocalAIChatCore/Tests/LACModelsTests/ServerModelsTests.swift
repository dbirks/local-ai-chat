import Foundation
import Testing
import LACModels

@Suite("Server contract models")
struct ServerModelsTests {
    @Test func profileDefaultsAndSecretFreeCoding() throws {
        let profile = ServerProfile(
            id: fixtureUUID,
            baseURLString: "https://homelab.example/v1",
            updatedAt: fixtureDate
        )
        #expect(profile.name == "homelab")
        #expect(profile.allowPrivateChats)

        let data = try JSONEncoder().encode(profile)
        let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        #expect(object?.count == 5)
        #expect(object?.keys.contains("apiKey") == false)
        #expect(object?.keys.contains("customHeaders") == false)
        #expect(object?.keys.contains("tlsPins") == false)
        #expect(object?.keys.contains("secrets") == false)
        #expect(try roundTrip(profile) == profile)
    }

    @Test func profileDecoderSuppliesDocumentedDefaults() throws {
        let data = Data(#"{"baseURLString":"https://homelab.example/v1"}"#.utf8)
        let profile = try JSONDecoder().decode(ServerProfile.self, from: data)
        #expect(profile.name == "homelab")
        #expect(profile.allowPrivateChats)
        #expect(profile.baseURLString == "https://homelab.example/v1")
    }

    @Test func secretsRoundTripWithoutChangingProfile() throws {
        let header = HTTPHeaderPair(name: "X-Test", value: "device-only")
        let pin = TLSPinRecord(
            host: "homelab.example",
            port: 443,
            fingerprintSHA256: "AAECAwQ=",
            target: .leafSPKI,
            pinnedAt: fixtureDate,
            subjectSummary: "Example leaf"
        )
        let secrets = ServerSecrets(
            apiKey: "device-only-key",
            customHeaders: [header],
            tlsPins: ["homelab.example:443": pin]
        )
        #expect(try roundTrip(secrets) == secrets)
        #expect(TLSPinTarget.allCases.count == 3)
        #expect(pin.target == .leafSPKI)
    }

    @Test func explicitProfileValuesRoundTrip() throws {
        let profile = ServerProfile(
            name: "studio",
            baseURLString: "http://192.168.1.20:8080/v1",
            allowPrivateChats: false,
            updatedAt: fixtureDate
        )
        let decoded = try roundTrip(profile)
        #expect(decoded.name == "studio")
        #expect(!decoded.allowPrivateChats)
        #expect(decoded.updatedAt == fixtureDate)
    }
}
