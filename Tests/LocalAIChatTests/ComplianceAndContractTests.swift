import Foundation
import Testing
@testable import LocalAIChat
import LACModels
import LANetworking

/// Contract tests baked into CI: App Store compliance plist keys, the ATS
/// runtime guard policy, secret-free `ServerProfile` serialization, and the
/// Quiet Glass theme tokens instantiating cleanly in both color schemes.
struct ComplianceAndContractTests {
    // MARK: - Info.plist compliance keys

    @Test func complianceKeysArePresentAndCorrect() throws {
        let plist = try #require(ComplianceAndContractTests.appInfoPlist())

        #expect(plist["ITSAppUsesNonExemptEncryption"] as? Bool == false)
        #expect(plist["CKSharingSupported"] as? Bool == true)

        for key in [
            "NSMicrophoneUsageDescription",
            "NSLocalNetworkUsageDescription",
            "NSPhotoLibraryAddUsageDescription",
        ] {
            let value = plist[key] as? String
            #expect(value != nil, "\(key) must exist in Info.plist")
            #expect(!(value ?? "").isEmpty, "\(key) must be a non-empty purpose string")
        }

        // The app never uses on-device speech recognition; declaring the key
        // would be a false privacy signal in App Review.
        #expect(plist["NSSpeechRecognitionUsageDescription"] == nil)
    }

    // MARK: - ATS runtime guard

    @Test func atsGuardAllowsPrivateAndTailscaleHosts() throws {
        let allowed = [
            "http://100.89.241.57:4000", // Tailscale CGNAT 100.64.0.0/10
            "http://192.168.1.50:11434", // RFC1918 192.168/16 (Ollama)
            "http://10.0.0.5:8080",      // RFC1918 10/8
            "http://172.16.4.9:11434",   // RFC1918 172.16/12
            "http://homelab.local",      // mDNS .local host
            "https://example.com",       // HTTPS is always fine
        ]
        for string in allowed {
            let url = try #require(URL(string: string))
            #expect(throws: Never.self) {
                try ATSGuard.validateTransportSecurity(for: url)
            }
        }
    }

    @Test func atsGuardRejectsPlainHTTPOnPublicHosts() {
        let rejected = [
            "http://example.com",
            "http://8.8.8.8",
            "http://api.openai.com",
        ]
        for string in rejected {
            guard let url = URL(string: string) else {
                Issue.record("Test URL \(string) is malformed")
                continue
            }
            #expect(throws: NetworkError.self) {
                try ATSGuard.validateTransportSecurity(for: url)
            }
        }
    }

    @Test func atsGuardClassifiesPrivateHosts() {
        #expect(ATSGuard.isPrivateHost("100.89.241.57"))
        #expect(ATSGuard.isPrivateHost("192.168.1.50"))
        #expect(ATSGuard.isPrivateHost("127.0.0.1"))
        #expect(ATSGuard.isPrivateHost("homelab.local"))
        #expect(!ATSGuard.isPrivateHost("example.com"))
        #expect(!ATSGuard.isPrivateHost("8.8.8.8"))
    }

    // MARK: - ServerProfile never carries secrets

    @Test func serverProfileSerializationExcludesSecrets() throws {
        let profile = ServerProfile(baseURLString: "http://homelab.local:11434/v1")
        let data = try JSONEncoder().encode(profile)
        let json = try #require(String(data: data, encoding: .utf8))

        #expect(!json.contains("apiKey"))
        #expect(!json.contains("customHeaders"))
        #expect(!json.contains("tlsPins"))

        // And the explicit CodingKeys allowlist only exposes safe metadata.
        let object = try #require(
            JSONSerialization.jsonObject(with: data) as? [String: Any]
        )
        let allowedKeys: Set<String> = [
            "id", "name", "baseURLString", "allowPrivateChats", "updatedAt",
        ]
        #expect(Set(object.keys) == allowedKeys)
    }

    // MARK: - Theme tokens

    @Test func themeColorsInstantiateInBothSchemes() {
        let dark = ThemeColors.resolved(for: .dark)
        let light = ThemeColors.resolved(for: .light)

        #expect(dark.scheme == .dark)
        #expect(light.scheme == .light)

        // Touch a representative slice of tokens so a broken initializer or
        // missing hex literal fails loudly here instead of at runtime.
        _ = dark.background
        _ = dark.sidebarBackground
        _ = dark.groupedCard
        _ = dark.textPrimary
        _ = dark.textSecondary
        _ = dark.textTertiary
        _ = dark.separator
        _ = light.background
        _ = light.sidebarBackground
        _ = light.groupedCard
        _ = light.textPrimary
        _ = light.textSecondary
        _ = light.textTertiary
        _ = light.separator
    }

    // MARK: - Helpers

    /// Locates the host app's Info.plist. When tests run inside the app host
    /// `Bundle.main` is the app bundle; otherwise scan all bundles for the
    /// app's plist (mirrors SmokeTests).
    private static func appInfoPlist() -> [String: Any]? {
        for bundle in [Bundle.main] + Bundle.allBundles {
            guard let url = bundle.url(forResource: "Info", withExtension: "plist"),
                  let data = try? Data(contentsOf: url),
                  let plist = try? PropertyListSerialization.propertyList(
                    from: data,
                    options: [],
                    format: nil
                  ) as? [String: Any],
                  plist["CFBundleDisplayName"] != nil else {
                continue
            }
            return plist
        }
        return nil
    }
}