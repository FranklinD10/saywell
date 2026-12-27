import DictationCore
import Foundation
import Observation

/// User settings, kept in UserDefaults.
@MainActor @Observable
final class Settings {
    @ObservationIgnored private let defaults: UserDefaults

    /// Minutes the app keeps the microphone open for the keyboard's fallback route after the
    /// last dictation. No longer shown in Settings: the keyboard records by itself, and the home
    /// screen's Listening pill turns the fallback off.
    var sessionMinutes: Int { didSet { defaults.set(sessionMinutes, forKey: "sessionMinutes2") } }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        sessionMinutes = defaults.object(forKey: "sessionMinutes2") as? Int ?? 60
    }
}
