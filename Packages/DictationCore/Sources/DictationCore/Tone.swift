import Foundation

/// How a dictation should read once it is typed. The speaker's pick stays on until changed.
public enum Tone: String, CaseIterable, Sendable, Codable {
    /// Tidied only: the speaker's own words.
    case clean
    case formal, casual, shorter

    public var title: String {
        switch self {
        case .clean: "Clean"
        case .formal: "Formal"
        case .casual: "Casual"
        case .shorter: "Shorter"
        }
    }

    /// The rewrite that makes text read this way. nil when tidying it is enough.
    public var style: Rewrite.Style? {
        switch self {
        case .clean: nil
        case .formal: .formal
        case .casual: .casual
        case .shorter: .shorter
        }
    }

    /// Shown while the rewrite runs.
    public var working: String { style == nil ? "Tidying up" : "Making it \(rawValue)" }
}

/// Text the keyboard typed, remembered so that it can be swapped for another version later.
/// Some boxes, such as a game's chat, never hand their text back to a keyboard, so this works
/// from the keyboard's own copy and only checks it against the box when the box can be read.
public struct TypedText: Sendable, Equatable {
    public let text: String
    /// True once the box has shown this text. From then on an empty box means the text is gone
    /// (a message that was sent), not that the box can't be read.
    private var seen = false

    public init(_ text: String) { self.text = text }

    /// Whether the text is still what sits just before the cursor, given what the box shows.
    public mutating func isStillThere(before context: String?) -> Bool {
        let context = context ?? ""
        guard !context.allSatisfy(\.isWhitespace) else { return !seen }
        guard context.hasSuffix(text) || isCutShort(context) else { return false }
        seen = true
        return true
    }

    /// iOS hands a keyboard only the end of a long text, often just its last line, so the box may
    /// show less than was typed. That end is either long, or begins where a word does.
    private func isCutShort(_ context: String) -> Bool {
        guard text.hasSuffix(context) else { return false }
        let startsAWord = context.first?.isWhitespace == true || text.dropLast(context.count).last?.isWhitespace == true
        return context.count >= 12 || startsAWord
    }
}

/// The dictation typed last, with what it was made from.
public struct LastDictation: Sendable, Equatable {
    /// The exact words said.
    public let raw: String
    /// The same words, tidied. Every tone is made from these, never from an earlier rewrite.
    public let clean: String
    /// False when only the plain rules tidied them, because the speaker wanted another tone.
    public let isTidied: Bool
    public var typed: TypedText
    /// The words in it that Saywell put right by itself.
    public let swapped: [Mishearing]

    public init(raw: String, clean: String, isTidied: Bool = true, typed: String, swapped: [Mishearing] = []) {
        self.swapped = swapped
        self.raw = raw
        self.clean = clean
        self.isTidied = isTidied
        self.typed = TypedText(typed)
    }
}

/// Boxes that hold a single line, such as a game's chat, where a line break sends the message.
public enum OneLine {
    public static func flatten(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    /// Games built with SDL type through a hidden box that they pad with a long run of spaces.
    public static func looksLikeGame(before context: String?) -> Bool {
        (context ?? "").prefix(while: { $0 == " " }).count >= 16
    }
}
