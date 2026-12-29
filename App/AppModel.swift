import DictationCore
import Foundation
import Observation
import UIKit
import UniformTypeIdentifiers

/// The app's single composition root: owns the store, the models and the session.
@MainActor @Observable
final class AppModel {
    let settings: Settings
    let selector: CleanerSelector
    let session: DictationSession
    let dictionary: DictionaryModel
    let voice: VoiceModel
    /// Counts the backups put back, for pages that show settings.
    var restores = 0
    let bridge: KeyboardBridge
    let onboarding: OnboardingModel
    /// How loud the speaker is right now, 0 to 1. Zero when not recording.
    private(set) var micLevel: Float = 0
    @ObservationIgnored let store: any DictationStore

    private(set) var dictations: [Dictation] = []
    /// Set by the Start dictation intent; the root view starts recording once it is on screen.
    var pendingStart = false
    @ObservationIgnored private var usingFakes = false

    static let shared = AppModel()

    init() {
        let settings = Settings()
        let selector = CleanerSelector()
        self.settings = settings
        self.selector = selector
        onboarding = OnboardingModel()

        let transcriber: any Transcriber
        var apple: AppleTranscriber?
        let cleaner: @Sendable () async -> (any Cleaner)?
        var fallback: @Sendable () async -> (any Cleaner)? = { nil }
        var root = URL.applicationSupportDirectory.appendingPathComponent("Dictations", isDirectory: true)
        #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-uiTestFakes") {
                root = FileManager.default.temporaryDirectory.appendingPathComponent("FakeDictations")
                try? FileManager.default.removeItem(at: root)
                transcriber = ScriptedTranscriber()
                cleaner = { ScriptedCleaner() }
                usingFakes = true
            } else {
                let real = AppleTranscriber()
                apple = real
                transcriber = real
                cleaner = { await selector.current() }
                fallback = { await selector.fallback() }
            }
        #else
            let real = AppleTranscriber()
            apple = real
            transcriber = real
            cleaner = { await selector.current() }
            fallback = { await selector.fallback() }
        #endif

        let store = FileDictationStore(root: root)
        self.store = store
        let dictionary = DictionaryModel(url: root.deletingLastPathComponent().appendingPathComponent(
            root.lastPathComponent == "FakeDictations" ? "fake-dictionary.json" : "dictionary.json"))
        self.dictionary = dictionary
        let voice: VoiceModel
        #if DEBUG
            voice = usingFakes ? ScriptedEars.voice(dictionary) : VoiceModel(folder: Self.voiceFolder, dictionary: dictionary)
        #else
            voice = VoiceModel(folder: Self.voiceFolder, dictionary: dictionary)
        #endif
        self.voice = voice
        session = DictationSession(
            transcriber: transcriber, store: store, cleaner: cleaner, fallbackCleaner: fallback,
            correct: { voice.correct(dictionary.correct($0)) })

        bridge = KeyboardBridge(
            session: session, transcriber: apple, link: DictateLink.link, settings: settings, store: store)

        // Launch housekeeping. Runs before any dictation starts.
        bridge.applyResults()
        _ = try? store.recoverOrphans(now: .now)
        _ = try? store.pruneAudio(now: .now)
        reload()

        NotificationCenter.default.addObserver(forName: StartSignal.notification, object: nil, queue: .main) {
            [weak self] _ in
            MainActor.assumeIsolated {
                StartSignal.pending = false
                self?.pendingStart = true
            }
        }
        if StartSignal.pending {
            StartSignal.pending = false
            pendingStart = true
        }

        // The raw transcript is copied the moment recording stops, and replaced by the cleaned
        // text when that is ready. Leaving the app early still leaves something to paste.
        session.onTranscribed = { [weak self] raw in self?.copy(raw) }

        bridge.onStoreChanged = { [weak self] in self?.reload() }
        bridge.onServing = { voice.setServingKeyboard($0) }

        apple?.onLevel = { [weak self] level in
            Task { @MainActor in self?.showLevel(level) }
        }
        #if DEBUG
            if usingFakes {
                // The scripted transcriber has no microphone: make a level that looks like speech.
                Task { [weak self] in
                    while true {
                        try? await Task.sleep(for: .milliseconds(60))
                        guard let self else { return }
                        if case .recording = self.session.state {
                            self.showLevel(Float.random(in: 0.25...0.85))
                        } else if self.micLevel != 0 {
                            self.showLevel(0)
                        }
                    }
                }
            }
        #endif

        let center = NotificationCenter.default
        center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) {
            [weak self] _ in
            MainActor.assumeIsolated { self?.appDidBecomeActive() }
        }

        session.onFinished = { [weak self] dictation in
            self?.copy(dictation.bestText)
            self?.reload()
        }
    }

    private static var voiceFolder: URL {
        URL.applicationSupportDirectory.appendingPathComponent("VoiceTraining", isDirectory: true)
    }
    /// True in scripted runs, which have no microphone.
    var usesFakes: Bool { usingFakes }

    /// The cleaners to compare on the test set.
    func evalCleaners() -> [any Cleaner] {
        #if DEBUG
            if usingFakes { return [ScriptedCleaner()] }
        #endif
        return selector.available()
    }

    func reload() {
        dictations = (try? store.all()) ?? []
    }

    /// Copies to this device only; the text is kept off Universal Clipboard.
    func copy(_ text: String) {
        UIPasteboard.general.setItems(
            [[UTType.utf8PlainText.identifier: text]], options: [.localOnly: true])
    }

    /// True while the recording sheet is up. A dictation started in the app opens it.
    var showsRecorder = false

    func startDictation() {
        guard !session.isBusy else { return }
        bridge.dictationStartedInApp()
        showsRecorder = true
        Task { await session.start() }
    }

    /// Stops recording and throws the dictation away.
    func cancelDictation() {
        Task { await session.cancel() }
    }

    var microphoneName: String { usingFakes ? "iPad Microphone" : AppleTranscriber.microphoneName }

    private func showLevel(_ level: Float) {
        micLevel = level
        bridge.share(level: level)
    }

    /// The keyboard opens the app with this to turn listening on.
    func open(_ url: URL) {
        guard url.scheme == DictateLink.listenURL.scheme, url.host == DictateLink.listenURL.host else { return }
        Task { await bridge.startListening() }
    }

    private func appDidBecomeActive() {
        bridge.applyResults()
        voice.refresh()
        if Brain.recordsFromApp, !bridge.isListening { Task { await bridge.startListening() } }
    }

    /// Called whenever the app becomes active. Starts recording when the Start dictation
    /// intent (Action Button, Control Center, Shortcuts) asked for it. Opening the app on its
    /// own just shows the home screen: the mic is one tap away.
    func autoStartIfNeeded() {
        // The first-run flow decides when the first recording happens.
        if onboarding.isShowing {
            pendingStart = false
            return
        }
        if pendingStart {
            pendingStart = false
            startDictation()
        }
    }

    /// Stops recording and finishes cleanup. Asks iOS for time to finish if the app is left meanwhile.
    func stopDictation() {
        let background = UIApplication.shared.beginBackgroundTask(withName: "Finish dictation")
        Task {
            await session.stop()
            await session.waitUntilSettled()
            UIApplication.shared.endBackgroundTask(background)
        }
    }

    /// A recording started in the app does not continue in the background: leaving ends it and keeps it.
    func appDidEnterBackground() {
        // A recording the keyboard asked for is meant to run in the background.
        guard !bridge.isRecordingForKeyboard else { return }
        if case .recording = session.state { stopDictation() }
    }

    func retry(_ dictation: Dictation) async -> Dictation {
        let result = await session.retry(dictation)
        reload()
        return result
    }

    func save(_ dictation: Dictation) {
        try? store.save(dictation)
        reload()
    }

    func delete(_ dictation: Dictation) {
        try? store.delete(dictation.id)
        reload()
    }

    func clearHistory() {
        guard !session.isBusy else { return }
        try? store.deleteAll()
        session.reset()
        reload()
    }
}
