import Foundation
import SwiftUI
import LACModels
import LAPersistence
import LAFeatureState

/// Editor for the active server. Non-secret profile data is committed through
/// the coordinator's setup flow; credentials and pins remain device-local.
@MainActor
public struct ServerSettingsView: View {
    @Bindable var coordinator: AppCoordinator
    @Bindable var setupStore: SetupStore

    @State private var serverName: String
    @State private var baseURL: String
    @State private var apiKey: String?
    @State private var headerDrafts: [SetupHeaderDraft]
    @State private var trustSelfSignedCert: Bool
    @State private var pinnedCertificates: [TLSPinRecord] = []

    @State private var isTesting = false
    @State private var isSaving = false
    @State private var localError: String?
    @State private var pinError: String?

    private let secretsStore: any SecretsStore

    @Environment(\.colorScheme) private var colorScheme

    public init(coordinator: AppCoordinator) {
        self.init(coordinator: coordinator, secretsStore: KeychainSecretsStore())
    }

    /// Internal injection keeps previews and UI tests on the same SecretsStore
    /// as the coordinator; production uses the device-local Keychain above.
    init(coordinator: AppCoordinator, secretsStore: any SecretsStore) {
        self.coordinator = coordinator
        self.setupStore = coordinator.setupStore
        self.secretsStore = secretsStore
        let profile = coordinator.serverProfile
        let setup = coordinator.setupStore

        _serverName = State(initialValue: profile?.name ?? setup.serverName)
        _baseURL = State(initialValue: profile?.baseURLString ?? setup.addressInput)
        _apiKey = State(initialValue: setup.apiKey)
        _headerDrafts = State(
            initialValue: setup.customHeaders.map { SetupHeaderDraft($0) }
        )
        _trustSelfSignedCert = State(initialValue: setup.trustSelfSignedCert)
        _pinnedCertificates = State(initialValue: [])
        _isTesting = State(initialValue: false)
        _isSaving = State(initialValue: false)
        _localError = State(initialValue: nil)
        _pinError = State(initialValue: nil)
    }

    private var theme: ThemeColors {
        ThemeColors.resolved(for: colorScheme)
    }

    private var apiKeyBinding: Binding<String?> {
        Binding(
            get: { apiKey },
            set: { apiKey = $0 }
        )
    }

    public var body: some View {
        Form {
            Section {
                fieldRow("Name") {
                    TextField("Server name", text: $serverName)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled(true)
                        .accessibilityLabel("Server name")
                        .accessibilityIdentifier("server-name")
                }
                fieldRow("Address") {
                    TextField("https://...", text: $baseURL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled(true)
                        .accessibilityLabel("Server address")
                        .accessibilityIdentifier("server-address")
                }
                fieldRow("API key") {
                    SetupAPIKeyField(apiKey: apiKeyBinding)
                        .accessibilityIdentifier("server-api-key")
                }
            } header: {
                Text("Server")
            }
            .background(cardBackground)

            Section {
                SetupHeaderEditor(drafts: $headerDrafts)
            } header: {
                Text("Custom headers")
            }
            .background(cardBackground)

            Section {
                Toggle(
                    "Trust a self-signed certificate",
                    isOn: $trustSelfSignedCert
                )
                .accessibilityIdentifier("server-trust-self-signed")

                Text("Only for this address")
                    .font(Typography.caption)
                    .foregroundStyle(theme.textSecondary)
            } header: {
                Text("Certificate trust")
            }
            .background(cardBackground)

            if let challenge = setupStore.pendingCertChallenge {
                Section {
                    VStack(alignment: .leading, spacing: 12) {
                        Label("The certificate isn’t trusted", systemImage: "lock.shield")
                            .font(Typography.rowTitle.weight(.semibold))
                            .foregroundStyle(theme.textPrimary)
                        Text(originLabel(host: challenge.host, port: challenge.port))
                            .font(Typography.secondary)
                            .foregroundStyle(theme.textSecondary)
                        Text(challenge.subjectSummary ?? "Subject summary unavailable")
                            .font(Typography.caption)
                            .foregroundStyle(theme.textSecondary)
                        Text("SHA-256 fingerprint")
                            .font(Typography.caption)
                            .foregroundStyle(theme.textSecondary)
                        Text(SetupFingerprint.format(challenge.fingerprintSHA256))
                            .font(Typography.modelID)
                            .foregroundStyle(theme.textPrimary)
                            .textSelection(.enabled)
                        SetupPrimaryAction(
                            title: "Trust & Connect",
                            loadingTitle: "Connecting…",
                            isLoading: setupStore.isConnecting,
                            identifier: "server-trust-connect",
                            action: {
                                Task { @MainActor in await trustAndConnect() }
                            }
                        )
                    }
                    .padding(14)
                    .background(
                        theme.statusWarningTintBackground,
                        in: RoundedRectangle(
                            cornerRadius: GlassTokens.cardCornerRadius,
                            style: .continuous
                        )
                    )
                } header: {
                    Text("Certificate review")
                }
            }

            Section {
                if pinnedCertificates.isEmpty {
                    Text("No pinned certificates")
                        .font(Typography.secondary)
                        .foregroundStyle(theme.textSecondary)
                        .padding(.vertical, 4)
                } else {
                    ForEach(pinnedCertificates.indices, id: \.self) { index in
                        pinRow(pinnedCertificates[index], index: index)
                    }
                }
            } header: {
                Text("TLS pins")
            } footer: {
                if let pinError {
                    Text(pinError)
                        .font(Typography.caption)
                        .foregroundStyle(theme.statusWarning)
                } else {
                    Text("Pinned certificates stay in this device’s Keychain.")
                        .font(Typography.caption)
                        .foregroundStyle(theme.textTertiary)
                }
            }
            .background(cardBackground)

            if let message = localError ?? setupStore.errorMessage {
                Section {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "exclamationmark.triangle")
                            .foregroundStyle(theme.statusWarning)
                            .accessibilityHidden(true)
                        Text(message)
                            .font(Typography.secondary)
                            .foregroundStyle(theme.textPrimary)
                    }
                    .padding(.vertical, 4)
                }
                .background(
                    theme.statusWarningTintBackground,
                    in: RoundedRectangle(
                        cornerRadius: GlassTokens.cardCornerRadius,
                        style: .continuous
                    )
                )
            }

            Section {
                SetupPrimaryAction(
                    title: "Test connection",
                    loadingTitle: "Testing…",
                    isLoading: isTesting,
                    isDisabled: isSaving,
                    identifier: "server-test-connection",
                    action: {
                        Task { @MainActor in await testConnection() }
                    }
                )
                SetupPrimaryAction(
                    title: "Save",
                    loadingTitle: "Saving…",
                    isLoading: isSaving,
                    isDisabled: isTesting,
                    identifier: "server-save",
                    action: {
                        Task { @MainActor in await saveChanges() }
                    }
                )
            }
        }
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .listStyle(.insetGrouped)
        .background(theme.background)
        .navigationTitle("Server")
        .accessibilityIdentifier("server-settings")
        .task {
            await loadPinnedCertificates()
        }
    }

    private var cardBackground: some View {
        RoundedRectangle(
            cornerRadius: GlassTokens.cardCornerRadius,
            style: .continuous
        )
        .fill(theme.groupedCard)
    }

    @ViewBuilder
    private func fieldRow<Content: View>(
        _ label: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        HStack(spacing: 12) {
            Text(label)
                .font(Typography.secondary)
                .foregroundStyle(theme.textSecondary)
                .frame(width: 78, alignment: .leading)
            content()
        }
    }

    private func pinRow(_ pin: TLSPinRecord, index: Int) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(originLabel(host: pin.host, port: pin.port))
                    .font(Typography.rowTitle.weight(.semibold))
                    .foregroundStyle(theme.textPrimary)
                Text(SetupFingerprint.format(pin.fingerprintSHA256))
                    .font(Typography.modelID)
                    .foregroundStyle(theme.textSecondary)
                    .textSelection(.enabled)
                if let subjectSummary = pin.subjectSummary {
                    Text(subjectSummary)
                        .font(Typography.caption)
                        .foregroundStyle(theme.textSecondary)
                }
            }

            Spacer(minLength: 8)
            Button(action: {
                Task { @MainActor in await removePin(at: index) }
            }) {
                Image(systemName: "trash")
                    .foregroundStyle(theme.destructiveText)
            }
            .buttonStyle(.plain)
            .frame(minWidth: 44, minHeight: 44)
            .accessibilityLabel("Remove pinned certificate for \(pin.host)")
        }
        .padding(.vertical, 8)
    }

    private func originLabel(host: String, port: Int) -> String {
        host.contains(":") ? "[\(host)]:\(port)" : "\(host):\(port)"
    }

    private func loadPinnedCertificates() async {
        guard let profile = coordinator.serverProfile else {
            pinnedCertificates = []
            return
        }

        do {
            let secrets = try await secretsStore.loadSecrets(for: profile.id)
            pinnedCertificates = Self.sortedPins(Array(secrets.tlsPins.values))
            if apiKey == nil {
                apiKey = secrets.apiKey
            }
            if headerDrafts.isEmpty {
                headerDrafts = secrets.customHeaders.map { SetupHeaderDraft($0) }
            }
            trustSelfSignedCert = trustSelfSignedCert
                || Self.containsPin(secrets.tlsPins.values, address: baseURL)
            pinError = nil
        } catch {
            pinError = error.localizedDescription
        }
    }

    private func testConnection() async {
        guard !isTesting, !isSaving else { return }
        do {
            try syncDraftToSetupStore()
            localError = nil
        } catch {
            localError = error.localizedDescription
            return
        }

        isTesting = true
        defer { isTesting = false }
        await setupStore.connect()
        updateConnectionStateAfterTest()
    }

    private func trustAndConnect() async {
        guard !setupStore.isConnecting else { return }
        do {
            try syncDraftToSetupStore()
            localError = nil
        } catch {
            localError = error.localizedDescription
            return
        }

        await setupStore.acceptSelfSignedAndRetry()
        updateConnectionStateAfterTest()
    }

    private func updateConnectionStateAfterTest() {
        if setupStore.step == .found {
            if let summary = setupStore.discoverySummary {
                coordinator.connectionState = .connected(latencyMs: summary.latencyMs)
            }
        } else {
            localError = setupStore.errorMessage
                ?? "The connection could not be tested."
        }
    }

    private func saveChanges() async {
        guard !isSaving, !isTesting else { return }
        do {
            try syncDraftToSetupStore()
            localError = nil
        } catch {
            localError = error.localizedDescription
            return
        }

        isSaving = true
        defer { isSaving = false }

        // SetupStore is the existing persistence boundary for both the profile
        // and ServerSecrets. A successful probe is required before completion.
        await setupStore.connect()
        guard setupStore.step == .found else {
            localError = setupStore.errorMessage
                ?? "Connect successfully before saving."
            return
        }

        await coordinator.completeSetup()
        if setupStore.step == .complete {
            localError = nil
            if let profile = coordinator.serverProfile {
                serverName = profile.name
                baseURL = profile.baseURLString
            }
            await loadPinnedCertificates()
        } else {
            localError = setupStore.errorMessage
                ?? "The server settings could not be saved."
        }
    }

    private func removePin(at index: Int) async {
        guard let profile = coordinator.serverProfile,
              pinnedCertificates.indices.contains(index) else { return }
        let removed = pinnedCertificates[index]

        do {
            var secrets = try await secretsStore.loadSecrets(for: profile.id)
            var remainingPins: [String: TLSPinRecord] = [:]
            for (key, pin) in secrets.tlsPins {
                let sameHost = Self.canonicalHost(pin.host)
                    == Self.canonicalHost(removed.host)
                if !(sameHost && pin.port == removed.port) {
                    remainingPins[key] = pin
                }
            }
            secrets.tlsPins = remainingPins
            try await secretsStore.saveSecrets(secrets, for: profile.id)

            pinnedCertificates = Self.sortedPins(Array(secrets.tlsPins.values))
            trustSelfSignedCert = Self.containsPin(
                secrets.tlsPins.values,
                address: baseURL
            )
            setupStore.trustSelfSignedCert = trustSelfSignedCert
            pinError = nil
        } catch {
            pinError = error.localizedDescription
        }
    }

    private func syncDraftToSetupStore() throws {
        let name = try SetupFormValidation.serverName(serverName)
        let address = try SetupFormValidation.baseURL(baseURL)
        let headers = try SetupFormValidation.headers(headerDrafts)

        setupStore.serverName = name
        setupStore.addressInput = address
        setupStore.apiKey = apiKey
        setupStore.customHeaders = headers
        setupStore.trustSelfSignedCert = trustSelfSignedCert

        serverName = name
        baseURL = address
        headerDrafts = headers.map { SetupHeaderDraft($0) }
    }

    private static func sortedPins(_ pins: [TLSPinRecord]) -> [TLSPinRecord] {
        pins.sorted { lhs, rhs in
            if lhs.host == rhs.host {
                return lhs.port < rhs.port
            }
            return lhs.host < rhs.host
        }
    }

    private static func canonicalHost(_ host: String) -> String {
        var value = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if value.hasPrefix("["), value.hasSuffix("]") {
            value = String(value.dropFirst().dropLast())
        }
        if value.hasSuffix(".") {
            value.removeLast()
        }
        return value
    }

    private static func containsPin<S: Sequence>(
        _ pins: S,
        address: String
    ) -> Bool where S.Element == TLSPinRecord {
        guard let url = URL(string: address), let host = url.host else {
            return false
        }
        let port = url.port ?? (url.scheme?.lowercased() == "http" ? 80 : 443)
        return pins.contains { pin in
            canonicalHost(pin.host) == canonicalHost(host) && pin.port == port
        }
    }
}
