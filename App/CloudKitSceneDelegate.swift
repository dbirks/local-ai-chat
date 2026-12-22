import Foundation
import SwiftUI

#if canImport(CloudKit)
import CloudKit
#endif

#if canImport(UIKit)
import UIKit
#endif

/// Carries a share invitation from UIKit's scene callbacks to SwiftUI.
///
/// The router is deliberately main-actor isolated: CloudKit metadata is a
/// UIKit/CloudKit object, while the joining view is a SwiftUI view. Keeping the
/// handoff on one actor also makes cold and warm acceptance follow the same
/// path without touching device credentials.
#if canImport(CloudKit)
@MainActor
public final class CloudKitShareRouter: ObservableObject {
    public static let shared = CloudKitShareRouter()

    @Published public var pendingShareMetadata: CKShare.Metadata?

    public init() {
        pendingShareMetadata = nil
    }

    public func route(_ metadata: CKShare.Metadata) {
        pendingShareMetadata = metadata
    }

    public func clearPendingShare() {
        pendingShareMetadata = nil
    }
}
#endif

#if canImport(UIKit) && canImport(CloudKit)
/// Supplies the scene delegate used by the scene-based SwiftUI app.
@MainActor
public final class LocalAIChatAppDelegate: NSObject, UIApplicationDelegate {
    public override init() {}

    public func application(
        _ application: UIApplication,
        configurationForConnecting session: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: session.role)
        configuration.delegateClass = LocalAIChatSceneDelegate.self
        return configuration
    }
}

/// Handles both ways iOS delivers a CloudKit share invitation.
@MainActor
public final class LocalAIChatSceneDelegate: NSObject, UIWindowSceneDelegate {
    public override init() {}

    /// A cold launch (or a newly created scene) carries metadata in the
    /// connection options rather than in the warm-launch callback below.
    public func scene(
        _ scene: UIScene,
        willConnectTo session: UISceneSession,
        options connectionOptions: UIScene.ConnectionOptions
    ) {
        if let metadata = connectionOptions.cloudKitShareMetadata {
            CloudKitShareRouter.shared.pendingShareMetadata = metadata
        }
    }

    /// A running or suspended app receives the invitation through this
    /// window-scene callback.
    public func windowScene(
        _ windowScene: UIWindowScene,
        userDidAcceptCloudKitShareWith metadata: CKShare.Metadata
    ) {
        CloudKitShareRouter.shared.pendingShareMetadata = metadata
    }
}
#endif
