import AppIntents

struct SaywellShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: StartDictationIntent(),
            phrases: ["Start \(.applicationName)", "Start dictation in \(.applicationName)"],
            shortTitle: "Start dictation", systemImageName: "mic.fill")
    }
}
