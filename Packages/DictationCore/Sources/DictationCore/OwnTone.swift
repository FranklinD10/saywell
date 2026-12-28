import Foundation

/// A tone the user made: a name and, in their own words, how a message should sound.
public struct OwnTone: Codable, Hashable, Sendable, Identifiable {
    public let id: UUID
    public var name: String
    public var how: String
    /// A message and how it should come out. A small model learns more from one example than from
    /// a long description. Both may be empty.
    public var said: String
    public var written: String

    public init(id: UUID = UUID(), name: String = "", how: String = "", said: String = "", written: String = "") {
        self.id = id
        self.name = name
        self.how = how
        self.said = said
        self.written = written
    }

    /// As many as still fit in the keyboard's bar.
    public static let most = 6
    public static let longestName = 16

    /// The tone as it is used: tidied, and nil while it has no name or doesn't say how to sound.
    public var ready: OwnTone? {
        func tidy(_ text: String, _ longest: Int) -> String { String(OneLine.flatten(text).prefix(longest)).trimmingCharacters(in: .whitespaces) }
        var tone = self
        tone.name = tidy(name, Self.longestName)
        tone.how = tidy(how, 400)
        tone.said = tidy(said, 200)
        tone.written = tidy(written, 300)
        return tone.name.isEmpty || TextStats.words(tone.how).isEmpty ? nil : tone
    }

    var example: (said: String, written: String)? { said.isEmpty || written.isEmpty ? nil : (said, written) }

    /// What the tone may add to a message without anyone saying it.
    var ownWords: String { [name, how, added].joined(separator: "\n") }

    /// What the example adds to the words that were said there. The rest of it is about something else.
    var added: String {
        guard let example else { return "" }
        let said = Set(TextStats.words(example.said))
        return example.written.split(separator: " ").filter { said.isDisjoint(with: TextStats.words(String($0))) }.joined(separator: " ")
    }

    /// To start from, as making up the first one is the hardest.
    public static let ideas = [
        OwnTone(
            name: "In character", how: "Like a calm police officer on duty: short, firm and polite. Call the other person sir or ma'am.",
            said: "get out of the car and show me your papers", written: "Sir, step out of the car and show me your papers, please."),
        OwnTone(
            name: "Radio", how: "Like talking on a radio: as few words as possible, and over at the end.",
            said: "i am at the garage now and i am waiting for you", written: "At the garage, waiting for you. Over."),
        OwnTone(
            name: "Business", how: "Like a friendly shop owner who wants to make a deal. Confident and warm, never pushy.",
            said: "i can sell you the car for five thousand", written: "I can let you have the car for five thousand. It's a good deal."),
    ]
}
