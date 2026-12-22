import Foundation
import SwiftUI
import LACModels
import LAFeatureState
import LAPersistence

@MainActor
public struct PrivacySettingsView: View {
    let coordinator: AppCoordinator

    public init(coordinator: AppCoordinator) {
        self.coordinator = coordinator
    }

    @State private var showClearCacheConfirmation = false
    @State private var showForgetConfirmation = false
    @State private var isWorking = false
    @State private var statusMessage: String?

    @Environment(\.colorScheme) private var colorScheme

    private var theme: ThemeColors {
        ThemeColors.resolved(for: colorScheme)
    }

    private var serverName: String {
        coordinator.serverProfile?.name ?? coordinator.setup.serverName
    }

    public var body: some View {
        List {
            Section(header: Text("Your privacy")) {
                PrivacyStatementRow(
                    symbol: "chart.bar.xaxis",
                    title: "Zero telemetry",
                    message: "No analytics, crash reporting, or tracking."
                )
                .listRowBackground(theme.groupedCard)

                PrivacyStatementRow(
                    symbol: "arrow.triangle.branch",
                    title: "Zero middleman servers",
                    message: "Chats go directly to your configured server and your iCloud."
                )
                .listRowBackground(theme.groupedCard)

                PrivacyStatementRow(
                    symbol: "key.fill",
                    title: "Device-only Keychain",
                    message: "API keys, custom header values, and TLS pins stay on this device and are never synced."
                )
                .listRowBackground(theme.groupedCard)
            }

            Section(
                header: Text("Local data"),
                footer: statusFooter
            ) {
                Button("Clear local cache") {
                    showClearCacheConfirmation = true
                }
                .foregroundStyle(theme.destructiveText)
                .frame(minHeight: 50, alignment: .leading)
                .listRowBackground(theme.groupedCard)

                Button("Forget server & sign out") {
                    showForgetConfirmation = true
                }
                .foregroundStyle(theme.destructiveText)
                .disabled(isWorking)
                .frame(minHeight: 50, alignment: .leading)
                .listRowBackground(theme.groupedCard)
            }
        }
        .listStyle(.insetGrouped)
        .quietSettingsListBackground()
        .navigationTitle("Privacy")
        .confirmationDialog(
            "Clear local cache?",
            isPresented: $showClearCacheConfirmation,
            titleVisibility: .visible
        ) {
            Button("Clear cache", role: .destructive) {
                clearLocalCache()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Cached server responses will be removed. Your chats and settings stay on this device.")
        }
        .confirmationDialog(
            "Forget server & sign out?",
            isPresented: $showForgetConfirmation,
            titleVisibility: .visible
        ) {
            Button("Forget server & sign out", role: .destructive) {
                forgetServer()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This signs out the current session and removes device-local credentials. Your iCloud data is not deleted.")
        }
    }

    @ViewBuilder
    private var statusFooter: some View {
        Text("Your chats go to \(serverName) and your iCloud. Nowhere else.")
            .font(Typography.caption)
            .foregroundStyle(theme.textSecondary)
        if let statusMessage {
            Text(statusMessage)
                .font(Typography.caption)
                .foregroundStyle(theme.textSecondary)
        }
    }

    private func clearLocalCache() {
        URLCache.shared.removeAllCachedResponses()
        statusMessage = "Local cache cleared."
    }

    private func forgetServer() {
        // AppCoordinator has no public persistent delete-server API yet.
        // Keep this action scoped to the active session and local credentials.
        guard !isWorking else { return }
        isWorking = true
        statusMessage = nil

        Task { @MainActor in
            if let profile = coordinator.serverProfile {
                let keychain = KeychainSecretsStore()
                try? await keychain.deleteSecrets(for: profile.id)
            }

            coordinator.setupStore.configurePersisted(nil)
            coordinator.serverProfile = nil
            coordinator.isOnboardingRequired = true
            coordinator.modelsSettingsStore.configure(
                serverProfile: nil,
                serverSecrets: nil,
                customizations: [],
                preferences: UserPreferences()
            )
            coordinator.modelsSettingsStore.resolvedModels = []
            coordinator.modelsSettingsStore.health = [:]
            coordinator.modelsSettingsStore.apiKey = nil
            coordinator.modelsSettingsStore.customHeaders = []
            coordinator.modelsSettingsStore.trustSelfSignedCert = false
            coordinator.chatSessionStore.activeConversation = nil
            coordinator.chatSessionStore.selectedModelID = nil
            coordinator.chatSessionStore.capabilities = ServerCapabilitiesSnapshot()
            coordinator.sidebarStore.currentParticipantID = nil
            coordinator.connectionState = .unreachable(
                retryInSeconds: 4,
                attempt: 0,
                lastError: nil
            )

            isWorking = false
            statusMessage = "Signed out of the current server session."
        }
    }
}

struct PrivacyStatementRow: View {
    let symbol: String
    let title: String
    let message: String

    @Environment(\.colorScheme) private var colorScheme

    private var theme: ThemeColors {
        ThemeColors.resolved(for: colorScheme)
    }

    public var body: some View {
        HStack(alignment: .top, spacing: 12) {
            SettingsSymbolTile(systemName: symbol, color: .gray, size: 30)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(Typography.rowTitle.weight(.semibold))
                    .foregroundStyle(theme.textPrimary)
                Text(message)
                    .font(Typography.secondary)
                    .foregroundStyle(theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 8)
        .frame(minHeight: 64, alignment: .leading)
    }
}
