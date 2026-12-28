import DictationCore
import Foundation
import UIKit

/// One dictation recorded and transcribed inside the keyboard, with no help from the app.
@MainActor
final class InKeyboardDictation {
    enum Event {
        case started(microphone: String)
        case level(Float)
        case text(String)
        /// Recording could not start or broke off. The keyboard falls back to the app.
        case failed(String)
    }

    var onEvent: ((Event) -> Void)?
    private(set) var startedAt: Date?

    private let capture: WebCapture
    private var speech: LiveSpeech?
    private var startTimeout: Task<Void, Never>?
    /// Fixes names in the transcript, from the app's personal dictionary.
    private var correct: (String) -> String = { $0 }
    #if DEBUG
        /// What a test says in place of a person.
        private var script: String?
    #endif

    /// Longest wait for the microphone before the keyboard gives up on recording here.
    static let startLimit: Duration = .seconds(5)

    init(host: UIView) {
        capture = WebCapture(host: host)
        capture.onEvent = { [weak self] event in self?.handle(event) }
    }

    /// The text heard so far, with the dictionary applied.
    var text: String { correct(speech?.text ?? "") }

    /// Counts the recordings, to tell a late answer from one that is still wanted.
    private var number = 0
    private var isWanted = false

    func start(dictionary: PersonalDictionary?) {
        correct = { dictionary?.apply(to: $0) ?? $0 }
        startedAt = nil
        speech?.cancel()
        speech = nil
        number += 1
        isWanted = true
        #if DEBUG
            if Scripted.listens { return start(script: Scripted.speech) }
        #endif
        // Gets ready while the microphone starts.
        speech = LiveSpeech { [weak self] heard in
            guard let self else { return }
            self.onEvent?(.text(self.correct(heard)))
        }
        capture.start()
        startTimeout = Task { [weak self] in
            try? await Task.sleep(for: Self.startLimit)
            guard !Task.isCancelled, let self, self.startedAt == nil else { return }
            await self.capture.stop(untilFree: true)
            self.onEvent?(.failed("the microphone didn't start"))
        }
    }

    /// Stops recording and returns the whole transcript.
    func stop() async -> String {
        startTimeout?.cancel()
        let mine = number
        isWanted = false
        #if DEBUG
            if let script {
                self.script = nil
                try? await Task.sleep(for: .milliseconds(500))
                return mine == number ? script : ""
            }
        #endif
        await capture.stop()
        // The user may have called this one off by now and started the next.
        guard mine == number, let speech else { return "" }
        guard startedAt != nil else {
            // The microphone never got going.
            speech.cancel()
            self.speech = nil
            return ""
        }
        let heard = await speech.finish()
        if self.speech === speech { self.speech = nil }
        return correct(heard)
    }

    /// Stops recording at once. Returns what was heard so far.
    @discardableResult
    func cancel() -> String {
        startTimeout?.cancel()
        isWanted = false
        #if DEBUG
            if let script {
                self.script = nil
                return script
            }
        #endif
        let heard = text
        speech?.cancel()
        speech = nil
        Task { await capture.stop() }
        return heard
    }

    #if DEBUG
        /// The words come in as they do from a person: in pieces, and with the full stop only at the end.
        private func start(script: String) {
            self.script = script
            startedAt = .now
            onEvent?(.started(microphone: "Test"))
            let words = script.split(separator: " ")
            let mine = number
            Task {
                for count in 1...max(1, words.count) {
                    try? await Task.sleep(for: .milliseconds(80))
                    guard mine == number, isWanted else { return }
                    var heard = words.prefix(count).joined(separator: " ")
                    if heard.last == "." { heard.removeLast() }
                    onEvent?(.text(heard))
                }
            }
        }
    #endif

    private func handle(_ event: WebCapture.Event) {
        switch event {
        case .started(let sampleRate, let microphone):
            // It can arrive just after the user called the recording off.
            guard isWanted else { return }
            startTimeout?.cancel()
            startedAt = .now
            speech?.begin(sampleRate: sampleRate)
            onEvent?(.started(microphone: microphone))
        case .chunk(let data):
            onEvent?(.level(Loudness.level(pcm16: data)))
            speech?.append(data)
        case .failed(let reason):
            // The keyboard decides what to do with what was heard, then calls cancel().
            startTimeout?.cancel()
            onEvent?(.failed(reason))
        }
    }
}
