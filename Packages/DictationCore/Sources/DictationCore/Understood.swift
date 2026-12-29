import Foundation

/// What was meant by what was heard: the message, and what was said to Saywell itself.
public struct Understood: Sendable {
    /// The message, with known mishearings put right.
    public let heard: VoiceMemory.Corrected
    /// The same with what was said to Saywell itself.
    public let all: VoiceMemory.Corrected
    public let command: SpokenCommand?
    /// The message as the speech engine heard it.
    public let original: String

    public init(_ raw: String, voice: VoiceMemory, sense: WordSense, own: [OwnTone] = [], language: OwnLanguage = .none) {
        /// Words that sound like the ones this person uses are left for an AI to judge.
        func withDoubts(_ heard: VoiceMemory.Corrected) -> VoiceMemory.Corrected {
            var heard = heard
            let known = heard.doubts.map(\.heard) + heard.swapped.flatMap { TextStats.words($0.meant) }
            heard.doubts += language.doubts(in: heard.text, sense: sense, besides: known)
            return heard
        }
        // Words this speaker is known to be misheard on are put right first.
        let all = voice.correct(raw, sense: sense)
        let command = SpokenCommand.find(in: raw, own: own) ?? SpokenCommand.find(in: all.text, own: own)
        let whole = withDoubts(all)
        self.all = whole
        original = command?.rest ?? raw
        self.command = command
        heard = command.map { withDoubts(voice.correct($0.rest, sense: sense)) } ?? whole
    }

    /// Whether what an AI made of the other one can be used for this one. The same words aren't
    /// enough: "I can't make it formal" is a message until a full stop comes in after "can't".
    public func isSame(as other: Understood) -> Bool {
        command?.order == other.command?.order && LiveWords.isSame(heard.text, other.heard.text)
    }
}
