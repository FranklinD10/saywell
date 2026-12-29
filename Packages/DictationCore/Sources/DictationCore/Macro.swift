import Foundation

/// A text saved in advance, such as a greeting or a command, that goes into a message with one tap.
/// Braces mark what has to be filled in each time: `{name}`, or `{reason: spam | insults}` to
/// choose from a few answers.
public struct Macro: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var text: String
    /// The heading it is found under. Empty for none.
    public var group: String
    /// What to know before using it, such as what has to be checked. Shown on its card.
    public var note: String?
    /// Its commands are shown once more, with the note, and want a second tap before they go out. For
    /// what can't easily be undone.
    public var asksFirst: Bool?

    public static let longestName = 40
    public static let longestNote = 400
    public static let longest = 4000

    public init(id: UUID = UUID(), name: String = "", text: String = "", group: String = "", note: String? = nil, asksFirst: Bool? = nil) {
        self.id = id
        self.name = name
        self.text = text
        self.group = group
        self.note = note
        self.asksFirst = asksFirst
    }

    /// The commands in it, such as "/help".
    public var commands: [String] { text.split(whereSeparator: \.isNewline).compactMap(Self.command) }

    /// The command a line starts with. nil when it is an ordinary message.
    static func command(_ line: some StringProtocol) -> String? {
        guard let word = line.split(whereSeparator: \.isWhitespace).first, word.count > 1, word.first == "/" else { return nil }
        return word.lowercased()
    }

    /// Fit to be kept: without stray spaces, and with a name. nil while there is no text.
    public var ready: Macro? {
        var ready = self
        ready.text = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.longest))
        guard !ready.text.isEmpty else { return nil }
        ready.name = String(OneLine.flatten(name).prefix(Self.longestName))
        if ready.name.isEmpty { ready.name = Self.name(for: ready.parts.text) }
        ready.group = String(OneLine.flatten(group).prefix(Self.longestName))
        let note = String(OneLine.flatten(note ?? "").prefix(Self.longestNote))
        ready.note = note.isEmpty ? nil : note
        if ready.asksFirst != true || ready.commands.isEmpty { ready.asksFirst = nil }
        return ready
    }

    /// The first words of a text, for when nobody gave it a name.
    private static func name(for text: String) -> String {
        var name = ""
        for word in OneLine.flatten(text).split(separator: " ") {
            guard name.count + word.count < 32 else { break }
            name += (name.isEmpty ? "" : " ") + word
        }
        return name.isEmpty ? String(text.prefix(32)) : name
    }

    /// The text as it is shown, where a blank is only its name, and the answers each blank offers.
    public var parts: (text: String, answers: [String: [String]]) {
        var words = ""
        var found: [String: [String]] = [:]
        var rest = text[...]
        while let start = rest.firstIndex(of: "{") {
            words += rest[..<start]
            let inside = rest[rest.index(after: start)...]
            guard let end = inside.firstIndex(where: { "{}".contains($0) || $0.isNewline }), inside[end] == "}",
                let blank = Self.blank(inside[..<end])
            else {
                words += "{"
                rest = inside
                continue
            }
            words += "{\(blank.name)}"
            var known = found[blank.name] ?? []
            for answer in blank.answers where !known.contains(answer) { known.append(answer) }
            found[blank.name] = known
            rest = inside[inside.index(after: end)...]
        }
        return (words + rest, found)
    }

    /// The same with these blanks filled in, by their names.
    public func filled(with answers: [String: String]) -> Macro {
        var filled = self
        for (name, answer) in answers {
            let blank = #"\{\s*"# + NSRegularExpression.escapedPattern(for: name) + #"\s*(:[^{}\n]*)?\}"#
            filled.text = filled.text.replacingOccurrences(
                of: blank, with: NSRegularExpression.escapedTemplate(for: answer), options: .regularExpression)
        }
        return filled
    }

    private static func blank(_ inside: Substring) -> (name: String, answers: [String])? {
        func pieces(_ text: Substring) -> [String] {
            text.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
        let halves = inside.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        let name = halves[0].trimmingCharacters(in: .whitespaces)
        if halves.count == 1, name.contains("|") { return ("choose", pieces(inside)) }
        guard !name.isEmpty, name.count <= longestName else { return nil }
        return (name, halves.count > 1 ? pieces(halves[1]) : [])
    }

    /// Ideas to start from.
    public static let ideas = [
        Macro(name: "Greeting", text: "Hi, this is {your name}. How can I help you?"),
        Macro(name: "Give me a moment", text: "Thank you for waiting. Please give me {minutes: 5 | 10 | 15} minutes to look into this."),
        Macro(name: "Goodbye", text: "Thank you for your patience. Have a great day!"),
        Macro(name: "A command", text: "/help {player ID} {reason: question | report}"),
    ]
}

/// All of the macros, in the order the user gave them.
public struct MacroList: Codable, Equatable, Sendable {
    public var macros: [Macro] = []
    /// The ones that came with the app, as they came. Each is added only once, so that one the user
    /// deleted stays away.
    private var taken: [Macro] = []

    public init(_ macros: [Macro] = []) { self.macros = macros }

    /// Adds what came with the app. True when there was something new. A corrected one takes the
    /// place of the one before, unless the user changed that.
    public mutating func take(_ supplied: [Macro]) -> Bool { Supplied.add(supplied, taken: &taken, to: &macros) }

    /// Whether this copy of the app brought macros of its own, and the ones of them nobody changed.
    public var bringsOwn: Bool { !taken.isEmpty }
    public var untouched: Set<UUID> { Set(macros.filter { taken.contains($0) }.map(\.id)) }

    /// The command of a line, when one of the macros says it has to be asked about first. It counts
    /// for that command however it got into the message.
    public func asksFirst(before line: String) -> String? {
        guard let command = Macro.command(line) else { return nil }
        return macros.contains { $0.asksFirst == true && $0.commands.contains(command) } ? command : nil
    }

    /// The headings, in the order they first appear.
    public var groups: [String] {
        var groups: [String] = []
        for macro in macros where !groups.contains(macro.group) { groups.append(macro.group) }
        return groups
    }
}
