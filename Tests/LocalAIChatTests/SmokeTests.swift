import Foundation
import Testing
@testable import LocalAIChat
import LACModels

struct SmokeTests {
    @Test func appAndModelsModuleAreLinked() {
        let profile = ServerProfile(baseURLString: "https://example.com")

        #expect(LocalAIChatApp.self is LocalAIChatApp.Type)
        #expect(profile.baseURLString == "https://example.com")
        #expect(profile.name == "homelab")
    }

    @Test func infoPlistContainsCoreComplianceKeys() {
        guard let plist = appInfoPlist() else {
            Issue.record("Could not locate the app Info.plist in the test bundles")
            return
        }

        #expect(plist["CFBundleDisplayName"] as? String == "Local AI Chat")
        #expect(plist["ITSAppUsesNonExemptEncryption"] as? Bool == false)
        #expect(plist["CKSharingSupported"] as? Bool == true)
        #expect((plist["UIBackgroundModes"] as? [String])?.contains("audio") == true)
        #expect((plist["UIBackgroundModes"] as? [String])?.contains("remote-notification") == true)
    }

    private func appInfoPlist() -> [String: Any]? {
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
