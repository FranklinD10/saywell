import Foundation

/// What was meant by what was heard: the message, and what was said to Saywell itself.
public struct Understood: Sendable {
    /// The message, with known mishearings put right.
    public let heard: VoiceMemory.Corrected
    /// The same with what was said to Saywell itself.
    public let all: VoiceMemory.Corrected
    public let command: SpokenCommand?

    public init(_ raw: String, voice: VoiceMemory, sense: WordSense, own: [OwnTone] = []) {
        // Words this speaker is known to be misheard on are put right first.
        let all = voice.correct(raw, sense: sense)
        let command = SpokenCommand.find(in: raw, own: own) ?? SpokenCommand.find(in: all.text, own: own)
        self.all = all
        self.command = command
        heard = command.map { voice.correct($0.rest, sense: sense) } ?? all
    }

    /// Whether what an AI made of the other one can be used for this one. The same words aren't
    /// enough: "I can't make it formal" is a message until a full stop comes in after "can't".
    public func isSame(as other: Understood) -> Bool {
        command?.order == other.command?.order && LiveWords.isSame(heard.text, other.heard.text)
    }
}
