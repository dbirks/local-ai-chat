import AppIntents

/// Registers the app's App Intents with the system so they appear in the
/// Shortcuts app, Siri, Spotlight suggestions, and the iPhone Action Button
/// assignment list — all from the single app target, with zero extra
/// provisioning profiles.
///
/// Every phrase interpolates `\(.applicationName)` so a future rename flows
/// through without touching any shortcut phrase.
struct LocalAIChatShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        [
            AppShortcut(
                intent: AskHomelabIntent(),
                phrases: [
                    "Ask \(.applicationName)",
                    "Ask my homelab \(.applicationName)",
                    "Query \(.applicationName)"
                ],
                shortTitle: "Ask homelab",
                systemImageName: "house.fill"
            ),
            AppShortcut(
                intent: StartLiveVoiceIntent(),
                phrases: [
                    "Start live voice in \(.applicationName)",
                    "Start a live voice call in \(.applicationName)"
                ],
                shortTitle: "Live voice",
                systemImageName: "waveform"
            ),
            AppShortcut(
                intent: StartDictationIntent(),
                phrases: [
                    "Dictate in \(.applicationName)",
                    "Start dictation in \(.applicationName)"
                ],
                shortTitle: "Dictation",
                systemImageName: "mic.fill"
            ),
            AppShortcut(
                intent: NewChatIntent(),
                phrases: [
                    "New chat in \(.applicationName)",
                    "Start a new chat in \(.applicationName)"
                ],
                shortTitle: "New chat",
                systemImageName: "square.and.pencil"
            )
        ]
    }
}