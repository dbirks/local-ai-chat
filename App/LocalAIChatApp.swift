import SwiftUI
import UIKit
import LACModels
import LAFeatureState

@main
struct LocalAIChatApp: App {
    @UIApplicationDelegateAdaptor(LocalAIChatAppDelegate.self) private var appDelegate
    @State private var coordinator = LiveAppFactory.makeCoordinator()

    var body: some Scene {
        WindowGroup {
            ThemedAppRoot(coordinator: coordinator)
                .preferredColorScheme(coordinator.preferences.appearance.colorScheme)
                .task {
                    await coordinator.bootstrap()
                }
        }
    }
}

/// Resolves the injected theme from the app preference, falling back to the
/// actual system scheme so “Match iPhone” remains dynamic.
@MainActor
private struct ThemedAppRoot: View {
    let coordinator: AppCoordinator

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let scheme = coordinator.preferences.appearance.colorScheme ?? colorScheme
        return RootContainerView(coordinator: coordinator)
            .environment(\.themeColors, ThemeColors.resolved(for: scheme))
    }
}
