import Foundation
import SwiftUI
import LACModels
import LAFeatureState

/// First-run connection form. The draft stays in SetupStore until a successful
/// connection; certificate review is deliberately inline and explicit.
@MainActor
public struct SetupConnectView: View {
    @Bindable var store: SetupStore

    @State private var headerDrafts: [SetupHeaderDraft]
    @State private var formError: String?

    @Environment(\.colorScheme) private var colorScheme

    public init(store: SetupStore) {
        self.store = store
        _headerDrafts = State(
            initialValue: store.customHeaders.map { SetupHeaderDraft($0) }
        )
    }

    private var theme: ThemeColors {
        ThemeColors.resolved(for: colorScheme)
    }

    private var apiKeyBinding: Binding<String?> {
        Binding(
            get: { store.apiKey },
            set: { store.apiKey = $0 }
        )
    }

    public var body: some View {
        Form {
            Section {
                fieldRow("Name") {
                    TextField("Server name", text: $store.serverName)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled(true)
                        .accessibilityLabel("Server name")
                        .accessibilityIdentifier("setup-server-name")
                }
                fieldRow("Address") {
                    TextField("https://...", text: $store.addressInput)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled(true)
                        .accessibilityLabel("Server address")
                        .accessibilityIdentifier("setup-server-address")
                }
                fieldRow("API key") {
                    SetupAPIKeyField(apiKey: apiKeyBinding)
                        .accessibilityIdentifier("setup-api-key")
                }
            } header: {
                Text("Connection")
            } footer: {
                Text("Works over Tailscale or your home network.")
                    .font(Typography.caption)
                    .foregroundStyle(theme.textTertiary)
            }
            .background(
                theme.groupedCard,
                in: RoundedRectangle(cornerRadius: GlassTokens.cardCornerRadius, style: .continuous)
            )

            Section {
                SetupHeaderEditor(drafts: $headerDrafts)
            } header: {
                Text("Headers")
            }
            .background(
                theme.groupedCard,
                in: RoundedRectangle(cornerRadius: GlassTokens.cardCornerRadius, style: .continuous)
            )

            Section {
                Toggle(
                    "Trust a self-signed certificate",
                    isOn: $store.trustSelfSignedCert
                )
                .accessibilityIdentifier("setup-trust-self-signed")

                Text("Only for this address")
                    .font(Typography.caption)
                    .foregroundStyle(theme.textSecondary)
            }
            .background(
                theme.groupedCard,
                in: RoundedRectangle(cornerRadius: GlassTokens.cardCornerRadius, style: .continuous)
            )

            if let challenge = store.pendingCertChallenge {
                Section {
                    certificateChallengeCard(challenge)
                } header: {
                    Text("Certificate review")
                }
            }

            if let message = formError ?? store.errorMessage {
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
                    in: RoundedRectangle(cornerRadius: GlassTokens.cardCornerRadius, style: .continuous)
                )
            }

            Section {
                SetupPrimaryAction(
                    title: "Connect",
                    loadingTitle: "Connecting…",
                    isLoading: store.isConnecting,
                    identifier: "setup-connect-button",
                    action: {
                        Task { @MainActor in await connect() }
                    }
                )
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }
        }
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .listStyle(.insetGrouped)
        .background(theme.background)
        .navigationTitle("Connect to your server")
        .accessibilityIdentifier("setup-connect")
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

    @ViewBuilder
    private func certificateChallengeCard(
        _ challenge: SelfSignedCertificateChallenge
    ) -> some View {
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

            VStack(alignment: .leading, spacing: 4) {
                Text("SHA-256 fingerprint")
                    .font(Typography.caption)
                    .foregroundStyle(theme.textSecondary)
                Text(SetupFingerprint.format(challenge.fingerprintSHA256))
                    .font(Typography.modelID)
                    .foregroundStyle(theme.textPrimary)
                    .textSelection(.enabled)
            }

            SetupPrimaryAction(
                title: "Trust & Connect",
                loadingTitle: "Connecting…",
                isLoading: store.isConnecting,
                identifier: "setup-trust-connect-button",
                action: {
                    Task { @MainActor in await trustAndConnect() }
                }
            )
        }
        .padding(14)
        .background(
            theme.statusWarningTintBackground,
            in: RoundedRectangle(cornerRadius: GlassTokens.cardCornerRadius, style: .continuous)
        )
    }

    private func originLabel(host: String, port: Int) -> String {
        host.contains(":") ? "[\(host)]:\(port)" : "\(host):\(port)"
    }

    private func connect() async {
        guard !store.isConnecting else { return }
        do {
            try prepareForConnection()
            formError = nil
        } catch {
            formError = error.localizedDescription
            return
        }
        await store.connect()
    }

    private func trustAndConnect() async {
        guard !store.isConnecting else { return }
        do {
            try prepareForConnection()
            formError = nil
        } catch {
            formError = error.localizedDescription
            return
        }
        await store.acceptSelfSignedAndRetry()
    }

    private func prepareForConnection() throws {
        let name = try SetupFormValidation.serverName(store.serverName)
        let address = try SetupFormValidation.baseURL(store.addressInput)
        let headers = try SetupFormValidation.headers(headerDrafts)

        store.serverName = name
        store.addressInput = address
        store.customHeaders = headers
        headerDrafts = headers.map { SetupHeaderDraft($0) }
    }
}

// MARK: - Shared setup form components

/// A local, editable representation of a device-local HTTP header pair.
struct SetupHeaderDraft: Identifiable, Equatable, Sendable {
    let id: UUID
    var name: String
    var value: String

    init(_ pair: HTTPHeaderPair) {
        self.id = pair.id
        self.name = pair.name
        self.value = pair.value
    }

    init(name: String = "", value: String = "") {
        self.id = UUID()
        self.name = name
        self.value = value
    }

    var pair: HTTPHeaderPair {
        HTTPHeaderPair(id: id, name: name, value: value)
    }
}

/// Validation and normalization are shared with Server Settings so both forms
/// enforce the same URL and HTTP-header rules before any request is made.
enum SetupFormValidation {
    static func serverName(_ input: String) throws -> String {
        let name = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            throw SetupFormValidationError.invalidName
        }
        return name
    }

    static func baseURL(_ input: String) throws -> String {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw SetupFormValidationError.invalidAddress
        }

        let withScheme = trimmed.contains("://") ? trimmed : "https://" + trimmed
        guard let components = URLComponents(string: withScheme),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              components.host != nil,
              components.user == nil,
              components.password == nil,
              components.query == nil,
              components.fragment == nil,
              let url = components.url else {
            throw SetupFormValidationError.invalidAddress
        }

        var normalized = components
        var path = normalized.path
        while path.hasSuffix("/") {
            path.removeLast()
        }
        if path.hasSuffix("/v1") {
            path = String(path.dropLast(3))
        }
        while path.hasSuffix("/") {
            path.removeLast()
        }
        normalized.path = path
        normalized.query = nil
        normalized.fragment = nil
        return normalized.url?.absoluteString ?? url.absoluteString
    }

    static func headers(_ drafts: [SetupHeaderDraft]) throws -> [HTTPHeaderPair] {
        var seenNames: Set<String> = []
        var result: [HTTPHeaderPair] = []

        for draft in drafts {
            guard !draft.name.contains("\r"), !draft.name.contains("\n"),
                  !draft.value.contains("\r"), !draft.value.contains("\n") else {
                throw SetupFormValidationError.invalidHeader("Header values must stay on one line.")
            }

            let name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let value = draft.value.trimmingCharacters(in: .whitespacesAndNewlines)
            let allowed = CharacterSet(
                charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789!#$%&'*+-.^_`|~"
            )
            guard !name.isEmpty,
                  !name.contains(":"),
                  name.unicodeScalars.allSatisfy({ allowed.contains($0) }) else {
                throw SetupFormValidationError.invalidHeader(
                    "Enter a valid header name without colons."
                )
            }
            guard seenNames.insert(name.lowercased()).inserted else {
                throw SetupFormValidationError.invalidHeader(
                    "Header names must be unique."
                )
            }
            result.append(
                HTTPHeaderPair(id: draft.id, name: name, value: value)
            )
        }
        return result
    }
}

enum SetupFormValidationError: LocalizedError, Equatable, Sendable {
    case invalidName
    case invalidAddress
    case invalidHeader(String)

    var errorDescription: String? {
        switch self {
        case .invalidName:
            return "Enter a server name."
        case .invalidAddress:
            return "Enter a valid HTTP or HTTPS server address."
        case .invalidHeader(let message):
            return message
        }
    }
}

/// Formats hexadecimal and base64 SHA-256 values for review without changing
/// the value sent to the pin store.
enum SetupFingerprint {
    static func format(_ fingerprint: String) -> String {
        let hexCandidate = fingerprint.replacingOccurrences(
            of: "[:\\s-]",
            with: "",
            options: .regularExpression
        )
        if hexCandidate.count == 64,
           hexCandidate.allSatisfy({ $0.isHexDigit }) {
            let characters = Array(hexCandidate)
            return stride(from: 0, to: characters.count, by: 2).map { index in
                String(characters[index...index + 1]).uppercased()
            }.joined(separator: ":")
        }

        let base64Candidate = fingerprint.replacingOccurrences(
            of: "\\s",
            with: "",
            options: .regularExpression
        )
        if let data = Data(base64Encoded: base64Candidate), data.count == 32 {
            return data.map { String(format: "%02X", $0) }.joined(separator: ":")
        }
        return fingerprint
    }
}

/// Secure API-key entry with an explicit reveal control.
struct SetupAPIKeyField: View {
    @Binding var apiKey: String?

    @State private var isRevealed = false

    var body: some View {
        HStack(spacing: 8) {
            if isRevealed {
                TextField("Optional", text: textBinding)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled(true)
                    .accessibilityLabel("API key, optional")
            } else {
                SecureField("Optional", text: textBinding)
                    .accessibilityLabel("API key, optional")
            }

            Button(action: { isRevealed.toggle() }) {
                Image(systemName: isRevealed ? "eye.slash" : "eye")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .frame(minWidth: 44, minHeight: 44)
            .accessibilityLabel(isRevealed ? "Hide API key" : "Reveal API key")
        }
    }

    private var textBinding: Binding<String> {
        Binding(
            get: { apiKey ?? "" },
            set: { apiKey = $0.isEmpty ? nil : $0 }
        )
    }
}

/// Expandable header editor. Values use SecureField and are only copied into
/// SetupStore's device-local draft when the form is validated.
struct SetupHeaderEditor: View {
    @Binding var drafts: [SetupHeaderDraft]

    @State private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(action: toggleEditor) {
                HStack(spacing: 8) {
                    Image(systemName: "plus")
                        .accessibilityHidden(true)
                    Text("Add a header")
                        .font(Typography.rowTitle)
                    Spacer(minLength: 8)
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(Typography.caption)
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("setup-add-header")

            if isExpanded {
                ForEach(drafts.indices, id: \.self) { index in
                    HStack(spacing: 8) {
                        TextField("Header key", text: nameBinding(for: index))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled(true)
                            .accessibilityLabel("Header key")
                        SecureField("Header value", text: valueBinding(for: index))
                            .accessibilityLabel("Header value")
                        Button(action: { _ = drafts.remove(at: index) }) {
                            Image(systemName: "minus.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .frame(minWidth: 44, minHeight: 44)
                        .accessibilityLabel("Remove header")
                    }
                }

                Button(action: { drafts.append(SetupHeaderDraft()) }) {
                    Label("Add another header", systemImage: "plus")
                        .font(Typography.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 4)
    }

    private func toggleEditor() {
        withAnimation {
            isExpanded.toggle()
        }
        if isExpanded, drafts.isEmpty {
            drafts.append(SetupHeaderDraft())
        }
    }

    private func nameBinding(for index: Int) -> Binding<String> {
        Binding(
            get: { drafts[index].name },
            set: { drafts[index].name = $0 }
        )
    }

    private func valueBinding(for index: Int) -> Binding<String> {
        Binding(
            get: { drafts[index].value },
            set: { drafts[index].value = $0 }
        )
    }
}
