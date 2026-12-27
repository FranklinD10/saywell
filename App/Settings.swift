import DictationCore
import Foundation
import Observation

/// User settings, kept in UserDefaults.
@MainActor @Observable
final class Settings {
    @ObservationIgnored private let defaults: UserDefaults

    /// Minutes the app keeps the microphone open for the keyboard after the last dictation, once
    /// "Record from the app" is on. The home screen's Listening pill turns it off too.
    var sessionMinutes: Int { didSet { defaults.set(sessionMinutes, forKey: "sessionMinutes2") } }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        sessionMinutes = defaults.object(forKey: "sessionMinutes2") as? Int ?? 60
    }
}
