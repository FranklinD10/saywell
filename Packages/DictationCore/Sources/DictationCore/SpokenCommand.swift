import Foundation

/// Something said to Saywell itself, at the end of a dictation or on its own: "make it formal".
/// Whatever could just as well be part of the message stays in the message, unless it starts with
/// the app's name: "Saywell, clean it up".
public struct SpokenCommand: Equatable, Sendable {
    public enum Order: Equatable, Sendable {
        case tone(Tone)
        /// The words as they were said, stutters and all.
        case exactWords
        /// Throws away what was just said, or the dictation before it when said on its own.
        case scratch
    }

    public let order: Order
    /// What was said before it. Empty when it was said on its own.
    public let rest: String

    public static func find(in heard: String, own: [OwnTone] = []) -> SpokenCommand? {
        guard var found = last(in: heard, own: own) else { return nil }
        // "Make it casual. No, make it formal." The last one counts, and none of them is typed.
        while !found.rest.isEmpty, let earlier = last(in: found.rest, own: own) ?? last(in: withoutDoubt(found.rest), own: own) {
            found = SpokenCommand(order: found.order, rest: earlier.rest)
        }
        return found
    }

    /// "… make it casual, no wait" without the "no wait".
    private static func withoutDoubt(_ rest: String) -> String {
        let words = words(of: rest)
        guard let last = words.lastIndex(where: { !["no", "wait", "sorry", "actually", "or", "rather", "and", "then"].contains($0.text) }),
            last + 1 < words.count
        else { return rest }
        return String(rest[..<words[last + 1].start])
    }

    // MARK: Finding it

    private struct Word {
        let text: String
        let start: String.Index
        /// A sentence ends after it.
        var isLast = false
    }

    private static func words(of heard: String) -> [Word] {
        var words: [Word] = []
        var index = heard.startIndex
        while let range = heard.range(of: #"[\p{L}\p{N}]+(?:['\u2019]\p{L}+)*"#, options: .regularExpression, range: index..<heard.endIndex) {
            if !words.isEmpty { words[words.count - 1].isLast = heard[index..<range.lowerBound].contains { ".?!\n".contains($0) } }
            words.append(Word(text: heard[range].lowercased().replacingOccurrences(of: "\u{2019}", with: "'"), start: range.lowerBound))
            index = range.upperBound
        }
        return words
    }

    private static func last(in heard: String, own: [OwnTone]) -> SpokenCommand? {
        let words = words(of: heard)
        // The longest phrase that is a command, so that a "please" in front goes with it.
        for start in max(0, words.count - 12)..<max(words.count, 0) {
            guard let order = order(of: words[start...].map(\.text)[...], isAlone: start == 0, own: own) else { continue }
            // "We need to make it formal" is a sentence of its own.
            if start > 0, !words[start - 1].isLast, leadsOn(words[..<start].suffix(5).map(\.text)) { return nil }
            var rest = String(heard[..<words[start].start])
            while let end = rest.last, end.isWhitespace || ",;:-\u{2013}\u{2014}".contains(end) { rest.removeLast() }
            if words[..<start].allSatisfy({ TextStats.fillers.contains($0.text) || $0.text == "no" }) { rest = "" }
            return SpokenCommand(order: order, rest: rest)
        }
        return nil
    }

    /// True when the words before "make it formal" make it part of their own sentence.
    private static func leadsOn(_ before: [String]) -> Bool {
        var before = before
        // "We should probably make it formal."
        while let last = before.last, adverbs.contains(last) { before.removeLast() }
        guard let last = before.popLast() else { return true }
        // "Can you make it formal" and "help me make it formal" go on. "Where are you" and "call me" end there.
        if ["you", "me", "him", "her", "them", "us"].contains(last) { return before.last.map(asks.contains) ?? true }
        return goesOn.contains(last)
    }

    private static let adverbs: Set<String> = [
        "actually", "probably", "definitely", "certainly", "really", "also", "rather", "still", "even", "only", "all", "both", "simply", "kindly",
        "finally", "first", "usually", "normally", "often", "sometimes", "better",
    ]
    private static let asks: Set<String> = [
        "can", "could", "will", "would", "should", "do", "did", "if", "when", "hope", "think", "once", "before", "after", "unless", "because", "that",
        "sure", "want", "need", "may", "might", "must", "how", "why", "so", "and", "but", "help", "let", "make", "have", "see", "saw", "watch", "ask",
        "asked", "tell", "told", "helped", "please",
    ]
    private static let goesOn: Set<String> = [
        "to", "i", "we", "he", "she", "they", "who", "that", "which", "not", "don't", "dont", "never", "can", "could", "can't", "cant", "cannot",
        "will", "would", "won't", "wont", "should", "must", "may", "might", "let", "lets", "let's", "help", "always", "didn't", "doesn't", "gonna",
        "gotta", "wanna", "did", "does", "do", "i'll", "we'll", "you'll", "he'll", "she'll", "they'll", "i'd", "we'd", "you'd", "how", "if", "when",
        "why", "people", "everybody", "everyone", "someone", "somebody", "nobody", "anyone", "anybody", "couldn't", "wouldn't", "shouldn't", "it'll",
        "that'll", "say", "says", "said", "saying", "maybe", "perhaps", "or", "because", "unless", "until", "whether", "than",
    ]

    // MARK: Understanding it

    private static let leads: Set<String> = ["please", "now", "and", "but", "then", "ok", "okay", "just", "so"]
    private static let ends: Set<String> = ["please", "now", "thanks"]
    private static let objects: Set<String> = ["it", "this", "that", "everything", "it all", "all of it", "the message", "my message", "this message", "the text", "this text"]
    private static let links: Set<String> = [
        "sound", "sounds", "look", "read", "more", "a", "an", "bit", "little", "very", "really", "to", "into", "in", "be", "like", "the", "my", "all", "me",
    ]
    private static let kinds: Set<String> = ["tone", "style", "voice", "way", "version", "words", "mode", "one", "message"]

    private static func order(of phrase: ArraySlice<String>, isAlone: Bool, own: [OwnTone]) -> Order? {
        var words = phrase
        while let first = words.first, leads.contains(first) { words.removeFirst() }
        let name = nameLength(words)
        words.removeFirst(name)
        if name > 0 { while let first = words.first, leads.contains(first) || ["can", "could", "you"].contains(first) { words.removeFirst() } }
        while let last = words.last, ends.contains(last) { words.removeLast() }
        if words.suffix(2) == ["for", "me"] { words.removeLast(2) }
        guard let first = words.first else { return nil }
        let isSure = isAlone || name > 0
        let after = words.dropFirst()
        let all = words.joined(separator: " ")

        if ["scratch that", "scratch it", "scratch this"].contains(all) { return .scratch }
        if name > 0, ["delete", "cancel", "remove", "forget"].contains(first), objects.contains(after.joined(separator: " ")) { return .scratch }
        if name > 0, ["never mind", "nevermind", "start over", "cancel"].contains(all) { return .scratch }

        if all.hasSuffix("my exact words") {
            let verb = all.dropLast("my exact words".count).trimmingCharacters(in: .whitespaces)
            if ["use", "keep", "type", "put", "write"].contains(verb) || (verb.isEmpty && isSure) { return .exactWords }
        }
        if name > 0, first == "clean", ["it up", "that up", "this up", "it", "up", "that"].contains(after.joined(separator: " ")) { return .tone(.clean) }
        if let tone = ["formalize": Tone.formal, "formalise": .formal, "shorten": .shorter][first],
            objects.contains(after.joined(separator: " ")) || (after.isEmpty && isSure)
        {
            return .tone(tone)
        }
        if ["make", "turn", "change", "put", "write", "say"].contains(first) {
            guard let object = (1...3).last(where: { after.count > $0 && objects.contains(after.prefix($0).joined(separator: " ")) }) else { return nil }
            return called(after.dropFirst(object), isSure: isSure, own: own).map(Order.tone)
        }
        // "Saywell, formal" and "In a formal tone, please". But "the short one" and "the short way" are answers to somebody.
        let last = words.last ?? ""
        let isTone = ["tone", "style", "voice", "mode", "version"].contains(last) || (first == "in" && ["way", "words"].contains(last))
        if name > 0 || (isAlone && words.count > 1 && isTone) { return called(words, isSure: name > 0, own: own).map(Order.tone) }
        return nil
    }

    /// How many words the app's name takes up at the start: it is often heard as "say well".
    private static func nameLength(_ words: ArraySlice<String>) -> Int {
        guard let first = words.first, words.count > 1 else { return 0 }
        if SoundAlike.score(first, "saywell") >= 0.9 { return 1 }
        let second = words[words.startIndex + 1]
        return words.count > 2 && ["well", "will", "whale", "wel"].contains(second) && ["say", "save", "sail", "sale", "see", "sell"].contains(first) ? 2 : 0
    }

    /// The tone that is meant by what comes after "make it".
    private static func called(_ words: ArraySlice<String>, isSure: Bool, own: [OwnTone]) -> Tone? {
        var words = words
        while !words.isEmpty {
            if let tone = tone(words, isSure: isSure, own: own) { return tone }
            // "A formal one", but not "formula one".
            if words.count > 1, let last = words.last, kinds.contains(last),
                last != "one" || ["formal", "casual", "shorter", "short"].contains(words[words.endIndex - 2]), let tone = tone(words.dropLast(), isSure: isSure, own: own) { return tone }
            guard let first = words.first, links.contains(first) else { return nil }
            words.removeFirst()
        }
        return nil
    }

    private static func tone(_ words: ArraySlice<String>, isSure: Bool, own: [OwnTone]) -> Tone? {
        let said = words.joined(separator: " ")
        let names = own.map { (name: self.words(of: $0.name).map(\.text).joined(separator: " "), tone: Tone.own($0)) }.filter { !$0.name.isEmpty }
        if let mine = names.first(where: { $0.name == said }) ?? names.first(where: { $0.name + "s" == said || $0.name == said + "s" }) { return mine.tone }
        switch said {
        case "formal", "formally", "polite", "professional", "less casual": return .formal
        case "casual", "casually", "friendly", "friendlier", "informal", "less formal": return .casual
        case "shorter": return .shorter
        case "short", "brief", "briefer": return isSure ? .shorter : nil
        case "clean", "cleaner": return isSure ? .clean : nil
        // Real words that sound like "formal", "casual" and "shorter".
        case "firm", "farm", "form", "warm", "firmer", "firmly", "farmer", "warmer", "normal", "female", "thermal", "cozy", "cosy", "shelter": return nil
        default: break
        }
        // An accent, or a noisy room: "make it former". A short name of the user's own sounds like too
        // many other words: "make it ready" is no "make it radio".
        let known = [("formal", Tone.formal), ("casual", .casual), ("shorter", .shorter)] + names.filter { $0.name.count >= 8 }.map { ($0.name, $0.tone) }
        let best = known.map { (tone: $0.1, score: SoundAlike.score(said, $0.0)) }.max { $0.score < $1.score }
        return best.flatMap { $0.score >= 0.87 ? $0.tone : nil }
    }
}
