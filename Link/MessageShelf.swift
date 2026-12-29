import DictationCore
import Foundation
import Speech

/// The messages that were sent, for as long as the user lets Saywell learn from them.
actor MessageShelf {
    static let shared = MessageShelf()

    /// What is known about how somebody writes.
    struct Known: Sendable {
        var messages = MessageMemory()
        var language = OwnLanguage.none
    }

    nonisolated static var isOn: Bool {
        get { DictateLink.defaults.object(forKey: "learnsFromSent") as? Bool ?? true }
        set { DictateLink.defaults.set(newValue, forKey: "learnsFromSent") }
    }

    /// Working out the words takes a moment, so it is only done again after a change.
    private var latest = Known()
    private var latestTexts: [String] = []

    func read() -> Known {
        guard Self.isOn else { return Known() }
        return known(DictateLink.place.readMessages())
    }

    /// Takes in a message that was sent. nil when there was nothing to learn from it.
    func learn(_ message: SentMessage) -> Known? {
        guard Self.isOn else { return nil }
        // The app may have thrown something out since.
        var messages = DictateLink.place.readMessages()
        guard messages.learn(message) else { return nil }
        try? DictateLink.place.writeMessages(messages)
        return known(messages)
    }

    /// Names for the speech engines to listen for: the dictionary's, and the ones in the messages.
    func names() -> [String] {
        let terms = DictateLink.place.readDictionary()?.entries.map(\.term) ?? []
        let known = Set(terms.map { $0.lowercased() })
        return terms + read().language.names.filter { !known.contains($0.lowercased()) }.prefix(100)
    }

    private func known(_ messages: MessageMemory) -> Known {
        // The user's own macros are in their words as well, so there is something to go by from day one.
        let texts = DictateLink.place.readMacros().macros.filter(\.commands.isEmpty).map(\.parts.text)
        if messages != latest.messages || texts != latestTexts {
            latest = Known(messages: messages, language: OwnLanguage(messages, texts: texts, before: latest.language))
            latestTexts = texts
        }
        return latest
    }
}

/// What an AI is told besides the text: which words may have been misheard, and how this person writes.
struct AskNotes: Sendable {
    var doubts: [VoiceMemory.Doubt] = []
    var known = MessageShelf.Known()
    var tone = Tone.clean.key

    var note: String? { VoiceMemory.note(for: doubts) }

    /// Apple's small model gets one or two messages to go by, and Gemini some more.
    func before(_ text: String, forGemini: Bool) -> String? {
        MessageMemory.note(
            examples: known.messages.examples(like: text, tone: tone, most: forGemini ? 5 : 2),
            names: forGemini ? Array(known.language.names.prefix(40)) : [])
    }
}

extension SpeechAnalyzer {
    /// Tells the speech engine for accents which names and words to expect. Apple's other one has no
    /// use for them.
    func listenForNames() async {
        // Apple asks for short phrases, and a hundred at most.
        let names = await MessageShelf.shared.names().filter { $0.split(separator: " ").count <= 3 }.prefix(100)
        guard !names.isEmpty else { return }
        let context = AnalysisContext()
        context.contextualStrings[.general] = Array(names)
        try? await setContext(context)
    }
}
