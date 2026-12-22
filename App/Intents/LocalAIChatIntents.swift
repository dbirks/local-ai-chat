import AppIntents
import Foundation
import LACModels
import LANetworking
import LAPersistence

// MARK: - Deep-link plumbing

/// Targets the app can open directly from Siri, Shortcuts, Spotlight, or the
/// iPhone Action Button via an App Intent.
public enum AppDeepLinkAction: String, Sendable, CaseIterable {
    case newChat
    case startDictation
    case startLiveVoice
}

public extension Notification.Name {
    /// Posted by `AppDeepLinkRouter` whenever an intent routes the app to a
    /// deep-link target. The notification's `object` is the posted
    /// `AppDeepLinkAction`; the app shell observes it to switch screens.
    static let localAIChatDeepLink = Notification.Name("localAIChat.deepLink")
}

/// Single source of truth for intent-driven navigation.
///
/// Intents navigate through `route(_:)`, which also records the action in
/// `pendingAction` so a cold launch — where Siri starts the app process and
/// the notification fires before the shell has subscribed — still lands on
/// the requested screen. The shell reads and clears the pending action once
/// via `consumePendingAction()`.
@MainActor
public final class AppDeepLinkRouter {
    public static let shared = AppDeepLinkRouter()

    /// The most recently routed action that has not been consumed yet.
    public static var pendingAction: AppDeepLinkAction?

    private init() {}

    /// Records `action` and posts `.localAIChatDeepLink` so a running shell
    /// can navigate immediately.
    public func route(_ action: AppDeepLinkAction) {
        Self.pendingAction = action
        NotificationCenter.default.post(name: .localAIChatDeepLink, object: action)
    }

    /// Returns the pending action (if any) and clears it. Called by
    /// `RootContainerView` when it appears.
    public static func consumePendingAction() -> AppDeepLinkAction? {
        guard let action = pendingAction else { return nil }
        pendingAction = nil
        return action
    }
}

// MARK: - Ask homelab

/// Sends a prompt to the configured homelab server's `/v1/chat/completions`
/// (non-streaming, ~30 s budget) and returns the answer as Siri dialog and
/// Shortcuts output — without opening the app. Secrets come from the
/// on-device Keychain and the request goes only to the user's own server.
struct AskHomelabIntent: AppIntent {
    static let title: LocalizedStringResource = "Ask homelab"
    static let description = IntentDescription(
        "Send a prompt to your self-hosted AI server and get the answer spoken or shown by Siri."
    )
    static let openAppWhenRun = false

    @Parameter(
        title: "Prompt",
        requestValueDialog: IntentDialog("What should I ask your homelab?")
    )
    var prompt: String

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        do {
            let answer = try await HomelabChatQuery.run(prompt: prompt)
            return .result(value: answer, dialog: IntentDialog(stringLiteral: answer))
        } catch let failure as HomelabIntentFailure {
            // Siri speaks the reason; Shortcuts receives an empty output so
            // downstream actions can branch on it.
            return .result(value: "", dialog: IntentDialog(stringLiteral: failure.reason))
        }
    }
}

// MARK: - Deep-link intents

/// Opens the app on the Live Voice screen.
struct StartLiveVoiceIntent: AppIntent {
    static let title: LocalizedStringResource = "Start live voice"
    static let description = IntentDescription("Open a live voice conversation with your homelab.")
    static let openAppWhenRun = true

    func perform() async throws -> some IntentResult {
        await AppDeepLinkRouter.shared.route(.startLiveVoice)
        return .result()
    }
}

/// Opens the app with the dictation bar listening.
struct StartDictationIntent: AppIntent {
    static let title: LocalizedStringResource = "Start dictation"
    static let description = IntentDescription("Start speaking a dictation in Local AI Chat.")
    static let openAppWhenRun = true

    func perform() async throws -> some IntentResult {
        await AppDeepLinkRouter.shared.route(.startDictation)
        return .result()
    }
}

/// Opens the app on a fresh chat.
struct NewChatIntent: AppIntent {
    static let title: LocalizedStringResource = "New chat"
    static let description = IntentDescription("Start a new chat in Local AI Chat.")
    static let openAppWhenRun = true

    func perform() async throws -> some IntentResult {
        await AppDeepLinkRouter.shared.route(.newChat)
        return .result()
    }
}
// MARK: - Homelab query machinery

/// A user-facing failure whose `reason` becomes the Siri dialog.
private struct HomelabIntentFailure: Error {
    let reason: String
}

/// Loads the device-local server configuration and runs one non-streaming
/// chat completion. Kept separate from the intent struct so every failure
/// path can be reasoned about independently.
private enum HomelabChatQuery {
    /// Siri's patience budget. A cold homelab model load can exceed this, so
    /// the failure dialog asks the user to retry rather than hanging.
    private static let requestTimeout: TimeInterval = 30

    static func run(prompt: String) async throws -> String {
        let (config, modelID) = try await loadConfiguration()
        let answer = try await completion(prompt: prompt, modelID: modelID, config: config)
        guard let answer, !answer.isEmpty else {
            throw HomelabIntentFailure(
                reason: "Your homelab returned an empty answer. Try rephrasing the prompt."
            )
        }
        return answer
    }

    // MARK: Configuration

    private static func loadConfiguration() async throws -> (EndpointConfiguration, String) {
        let repository = try makeRepository()
        guard let profile = try await repository.loadServerProfile(),
              let baseURL = URLNormalizer.normalize(profile.baseURLString) else {
            throw HomelabIntentFailure(
                reason: "No homelab server is set up yet. Open Local AI Chat and finish the first-run setup."
            )
        }
        try ATSGuard.validateTransportSecurity(for: baseURL)

        // Secrets are optional for a request; a missing key simply means the
        // server does not require one. Values never leave the device.
        var secrets = ServerSecrets()
        if let stored = try? await KeychainSecretsStore().loadSecrets(for: profile.id) {
            secrets = stored
        }
        let apiKey = secrets.apiKey.flatMap { $0.isEmpty ? nil : $0 }
        let config = EndpointConfiguration(
            baseURL: baseURL,
            apiKey: apiKey,
            customHeaders: secrets.customHeaders
        )
        let modelID = try await resolveChatModelID(repository: repository, config: config)
        return (config, modelID)
    }

    private static func resolveChatModelID(
        repository: ChatRepository,
        config: EndpointConfiguration
    ) async throws -> String {
        if let preferred = try await repository.loadPreferences().modalityDefaults.chatModelID,
           !preferred.isEmpty {
            return preferred
        }
        // Fall back to the server's first advertised model so a fresh install
        // without an explicit chat-model choice still answers.
        if let first = try? await firstAdvertisedModelID(config: config), !first.isEmpty {
            return first
        }
        throw HomelabIntentFailure(
            reason: "Pick a chat model for your homelab in Local AI Chat, then ask again."
        )
    }

    /// Mirrors the same SQLite file the app uses. The intent process may run
    /// while the app holds its own writer; reads are WAL-safe.
    private static func makeRepository() throws -> ChatRepository {
        let support = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? FileManager.default.temporaryDirectory
        let databaseURL = support
            .appendingPathComponent("LocalAIChat", isDirectory: true)
            .appendingPathComponent("localaichat.sqlite")
        return ChatRepository(databaseManager: try DatabaseManager(databaseURL: databaseURL))
    }

    // MARK: Networking

    private static func completion(
        prompt: String,
        modelID: String,
        config: EndpointConfiguration
    ) async throws -> String? {
        guard let url = URLNormalizer.endpointURL(
            baseURL: config.baseURL,
            endpoint: .chatCompletions
        ) else {
            throw HomelabIntentFailure(
                reason: "The homelab server URL isn't valid. Fix it in Local AI Chat's Settings."
            )
        }
        var request = makeRequest(url: url, method: "POST", config: config)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = requestTimeout
        request.httpBody = try JSONEncoder().encode(ChatCompletionRequest(
            model: modelID,
            messages: [ChatRequestMessage(role: "user", content: prompt)],
            stream: false
        ))

        do {
            let response = try await URLSessionHTTPTransport().data(for: request)
            guard (200..<300).contains(response.statusCode) else {
                throw HomelabIntentFailure(
                    reason: Self.serverMessage(statusCode: response.statusCode, body: response.body)
                )
            }
            let payload = try JSONDecoder().decode(
                ChatCompletionPayload.self,
                from: response.body
            )
            return payload.choices.first?.message.content
        } catch let failure as HomelabIntentFailure {
            throw failure
        } catch let error as URLError where error.code == .timedOut {
            throw HomelabIntentFailure(
                reason: "Your homelab server took too long to answer. Try again."
            )
        } catch is DecodingError {
            throw HomelabIntentFailure(
                reason: "Your homelab server returned an unexpected response. Try again."
            )
        } catch {
            throw HomelabIntentFailure(
                reason: "Couldn't reach your homelab server. Check that it's online, then ask again."
            )
        }
    }

    private static func firstAdvertisedModelID(config: EndpointConfiguration) async throws -> String? {
        guard let url = URLNormalizer.endpointURL(baseURL: config.baseURL, endpoint: .models) else {
            return nil
        }
        var request = makeRequest(url: url, method: "GET", config: config)
        request.timeoutInterval = requestTimeout
        let response = try await URLSessionHTTPTransport().data(for: request)
        guard (200..<300).contains(response.statusCode),
              let payload = try? JSONDecoder().decode(
                  ModelListPayload.self,
                  from: response.body
              ) else {
            return nil
        }
        return payload.data.first?.id
    }

    /// Same header policy as the app's request builder: Bearer key first,
    /// explicit gateway headers last. Header values never reach a log.
    private static func makeRequest(
        url: URL,
        method: String,
        config: EndpointConfiguration
    ) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        if let apiKey = config.apiKey {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        for pair in config.customHeaders {
            request.setValue(pair.value, forHTTPHeaderField: pair.name)
        }
        return request
    }

    /// Best-effort extraction of the server's own error text (OpenAI, FastAPI,
    /// and plain `{"error": "..."}` shapes) with quiet fallbacks.
    private static func serverMessage(statusCode: Int, body: Data) -> String {
        if let object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] {
            if let error = object["error"] as? [String: Any],
               let message = error["message"] as? String, !message.isEmpty {
                return message
            }
            if let error = object["error"] as? String, !error.isEmpty { return error }
            if let detail = object["detail"] as? String, !detail.isEmpty { return detail }
        }
        switch statusCode {
        case 401, 403:
            return "Your homelab server rejected the request. Check the API key in Local AI Chat's Settings."
        case 429:
            return "Your homelab server is rate-limiting requests. Try again in a moment."
        default:
            return "Your homelab server returned an error (HTTP \(statusCode)). Open Local AI Chat for details."
        }
    }
}

// MARK: - Wire payloads (non-streaming only)

private struct ChatCompletionPayload: Decodable {
    struct Choice: Decodable {
        struct Message: Decodable {
            let content: String?
        }
        let message: Message
    }
    let choices: [Choice]
}

private struct ModelListPayload: Decodable {
    struct Model: Decodable {
        let id: String
    }
    let data: [Model]
}
