import Foundation

/// Follows a dictation in its box after it was typed, to learn from the words that are put right
/// by hand before the message is sent.
public struct CorrectionWatch: Sendable {
    private let typed: String
    private let heard: String
    private let swapped: [Mishearing]
    private let words: [String]
    /// The box as it last looked with this message still in it.
    public private(set) var latest: String?
    /// Whether the message was still whole when the box was last looked at.
    private var isWhole = false
    /// The message was there and is gone: sent, or deleted.
    public private(set) var isOver = false
    /// It went at once, as a message does when it is sent. One that is deleted goes bit by bit.
    public private(set) var wasSent = false

    /// `heard` is what the transcriber made of it, and `swapped` what was corrected since.
    public init(typed: String, heard: String, swapped: [Mishearing]) {
        self.typed = typed
        self.heard = heard
        self.swapped = swapped
        words = TextStats.words(typed)
    }

    /// How much of a message has to be left to call it the same one. Of two words one may be wrong.
    static func least(of words: Int) -> Double { words == 2 ? 0.5 : 0.6 }

    /// Called whenever the box changes, with the part of it around the cursor.
    public mutating func look(at box: String) {
        var there = TextStats.words(box).reduce(into: [String: Int]()) { $0[$1, default: 0] += 1 }
        var found = 0
        for word in words where (there[word] ?? 0) > 0 {
            there[word]! -= 1
            found += 1
        }
        if !words.isEmpty, Double(found) >= Self.least(of: words.count) * Double(words.count) {
            latest = box
            isWhole = true
            isOver = false
        } else if latest != nil, box.allSatisfy(\.isWhitespace) {
            isOver = true
            wasSent = isWhole
        } else {
            isWhole = false
        }
    }

    /// Notes what was changed. False when the message was left as it was typed, or can't be read.
    public func teach(_ memory: inout VoiceMemory, known: [Mishearing] = [], isWord: (String) -> Bool = { _ in true }) -> Bool {
        guard let latest else { return false }
        let before = memory
        memory.learn(typed: typed, heard: heard, now: latest, swapped: swapped, known: known, isWord: isWord)
        return memory != before
    }
}
