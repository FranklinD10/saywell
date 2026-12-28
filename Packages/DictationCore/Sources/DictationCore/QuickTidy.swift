import Foundation

/// Decides when the plain rules have done all there is to do. Most chat messages are one short,
/// clear sentence: an AI would hand those back unchanged, a second or two later.
public enum QuickTidy {
    static let longest = 30

    /// Words that may be filler, a change of mind or the start of a list. Those need judgement.
    private static let unclear = [
        "like", "you know", "basically", "literally", "actually", "so", "well", "i mean", "sort of", "kind of",
        "sorry", "wait", "rather", "scratch that", "number", "first", "second", "following", "these are", "quote",
        "says", "said", "then",
    ]

    /// `text` is the transcript after the rules.
    public static func isEnough(_ text: String) -> Bool {
        let words = TextStats.words(text)
        guard (1...longest).contains(words.count), let first = text.first(where: { !$0.isWhitespace }) else { return false }
        // The transcript came with its capital and its full stop, and holds two sentences at most.
        let ends = text.filter { ".?!".contains($0) }.count
        guard !first.isLowercase, let last = text.last, ".?!".contains(last), ends <= 2, !text.contains("\n") else { return false }
        // A word said twice in a row.
        guard !zip(words, words.dropFirst()).contains(where: { $0 == $1 }) else { return false }
        let spoken = " " + words.joined(separator: " ") + " "
        return !unclear.contains { spoken.contains(" \($0) ") }
    }
}
