import Foundation

/// Compares what was heard while somebody spoke with what was heard in the end.
public enum LiveWords {
    /// True when an AI would make the same of both. Speech-to-text puts in its full stops and commas
    /// last, and the AI sets its own anyway. A question mark does matter, and so does the capital of
    /// a name.
    public static func isSame(_ early: String, _ final: String) -> Bool {
        let early = words(early), final = words(final)
        guard early.count == final.count else { return false }
        var isStart = true
        for (a, b) in zip(early, final) {
            guard a.word == b.word || (isStart && a.word.lowercased() == b.word.lowercased()) else { return false }
            // The next word may have got a capital only because a full stop came in before it.
            isStart = a.endsSentence || b.endsSentence
        }
        return true
    }

    private static func words(_ text: String) -> [(word: String, endsSentence: Bool)] {
        text.replacingOccurrences(of: "’", with: "'").split(whereSeparator: \.isWhitespace).map { word in
            var word = word
            var ends = false
            while let last = word.last, ".,;:…".contains(last) {
                if ".…".contains(last) { ends = true }
                word.removeLast()
            }
            if let last = word.last, "?!".contains(last) { ends = true }
            return (String(word), ends)
        }
    }
}
