/// A finished dictation: the text to type, with what it was made from.
public struct Draft: Sendable, Equatable {
    /// The words of the message as they were said, without a command at the end.
    public var raw: String
    /// Everything that was said. Only differs from `raw` when a part was taken for a command.
    public var said: String
    /// The same words, tidied. Every tone is made from these, never from an earlier rewrite.
    public var clean: String
    /// False when only the plain rules tidied them, because the speaker wanted another tone.
    public var isTidied: Bool
    /// The words in it that Saywell put right by itself.
    public var swapped: [Mishearing]
    public var tone: Tone
    public var text: String
    /// What an AI made of these words before, by the key of the tone: going back to a tone takes no time.
    public var made: [String: String] = [:]
    /// The words as the speech engine heard them, before any were put right. nil when they were typed.
    public var heard: String?

    public init(
        raw: String, said: String? = nil, clean: String, isTidied: Bool = true, swapped: [Mishearing] = [], tone: Tone = .clean, text: String,
        heard: String? = nil
    ) {
        self.heard = heard
        self.raw = raw
        self.said = said ?? raw
        self.clean = clean
        self.isTidied = isTidied
        self.swapped = swapped
        self.tone = tone
        self.text = text
    }

    /// What the arrow puts back: the exact words of the message, and after those everything that
    /// was said, in case a part was wrongly taken for a command. nil when that is what it shows.
    public var exactWords: String? { text == raw ? (said == raw ? nil : said) : raw }

    /// This dictation with more said after it.
    public func adding(_ next: Draft) -> Draft {
        Draft(
            raw: OneLine.joined(raw, next.raw), said: OneLine.joined(said, next.said), clean: OneLine.joined(clean, next.clean),
            isTidied: isTidied && next.isTidied, swapped: swapped + next.swapped, tone: tone, text: OneLine.joined(text, next.text),
            heard: heard.flatMap { first in next.heard.map { OneLine.joined(first, $0) } })
    }
}
