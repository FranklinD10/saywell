import Foundation

/// One way the transcriber mishears one person: "former" came out when they said "formal".
public struct Mishearing: Codable, Sendable, Equatable, Identifiable {
    /// In small letters, with single spaces.
    public var heard: String
    /// As it should be written.
    public var meant: String
    /// How often this happened.
    public var times: Double
    /// How often `heard` came out and was right.
    public var right: Double
    /// Learned from a line that was read out, so there is no doubt about it. A change made to a
    /// message may be a change of mind, so once is only enough next to the same words.
    public var isCertain: Bool
    /// The words it stood between when it was put right by hand: "he _ me". Files from before 0.8
    /// don't have it.
    public var near: [String]?

    public var id: String { Self.id(heard, meant) }

    public init(heard: String, meant: String, times: Double = 1, right: Double = 0, isCertain: Bool) {
        self.heard = Self.plain(heard)
        self.meant = meant
        self.times = times
        self.right = right
        self.isCertain = isCertain
    }

    /// How many of the words next to it now were there before too: 2 for both.
    func sidesKnown(_ previous: String?, _ next: String?) -> Int {
        let now = (previous ?? "", next ?? "")
        return (near ?? []).map { place in
            let parts = place.components(separatedBy: " _ ")
            guard parts.count == 2 else { return 0 }
            let (left, right) = (parts[0] == now.0, parts[1] == now.1)
            // The start or the end of a sentence only tells something together with a word.
            if left, right { return now.0.isEmpty && now.1.isEmpty ? 1 : 2 }
            return (left && !now.0.isEmpty) || (right && !now.1.isEmpty) ? 1 : 0
        }.max() ?? 0
    }

    static func id(_ heard: String, _ meant: String) -> String { plain(heard) + " > " + meant }
    static func plain(_ text: String) -> String {
        text.lowercased().replacingOccurrences(of: "\u{2019}", with: "'")
            .split { !($0.isLetter || $0.isNumber || $0 == "'") }.joined(separator: " ")
    }
}

/// What is known about English words, to judge which one fits a sentence.
public struct WordSense: Sendable {
    /// How much the words on both sides speak for a word, in nats. 0 when they say nothing.
    public var support: @Sendable (_ word: String, _ previous: String?, _ next: String?) -> Double
    public var isWord: @Sendable (String) -> Bool

    public init(
        support: @escaping @Sendable (_ word: String, _ previous: String?, _ next: String?) -> Double,
        isWord: @escaping @Sendable (String) -> Bool
    ) {
        self.support = support
        self.isWord = isWord
    }

    /// Knows no words, so nothing speaks for or against any of them.
    public static let none = WordSense(support: { _, _, _ in 0 }, isWord: { _ in false })
}

/// Everything learned about how one person's speech comes out as text. It grows with the lines
/// they read out and with the words they correct, and stays on the device.
public struct VoiceMemory: Codable, Sendable, Equatable {
    public private(set) var mishearings: [Mishearing] = []
    /// Ids the user threw out, so that they are not learned again.
    public private(set) var forgotten: Set<String> = []

    /// More than anyone will teach it. The oldest go first.
    static let limit = 400

    public init() {}

    // MARK: Learning

    /// Notes what came out when `line` was read out.
    public mutating func learn(line: String, heard: String) { learn(lines: [(line, heard)]) }

    /// Notes what came out when these lines were read out. The mistakes of all lines come first, so
    /// that a word also counts as right when it came out right before the line that got it wrong.
    public mutating func learn(lines: [(line: String, heard: String)]) {
        var right: [[String]] = []
        for (line, heard) in lines {
            let match = WordMatch(meant: line, heard: heard)
            let changes = match.changes.filter { SoundAlike.score($0.meant, $0.heard) >= 0.35 }
            // Too different: the wrong line was read, or the recording failed.
            let explained = match.marks.filter(\.isRight).count + changes.reduce(0) { $0 + $1.meant.split(separator: " ").count }
            guard match.words > 0, Double(explained) >= 0.6 * Double(match.marks.count) else { continue }
            for change in changes { add(change, isCertain: true) }
            right.append(match.right)
        }
        for words in right { cameOutRight(words, weight: 1) }
    }

    /// Notes what somebody changed in a message after it was typed. `heard` is what the transcriber
    /// made of it: a word an AI brought in says nothing about the speaker. `swapped` are the words
    /// that this memory had put in itself.
    /// `known` is all that was learned, here and in the app, so that a pair the app knows about can
    /// lose its good name here.
    public mutating func learn(
        typed: String, heard: String? = nil, now: String, swapped: [Mishearing] = [], known: [Mishearing] = [],
        isWord: (String) -> Bool = { _ in true }
    ) {
        let spoken = " " + TextStats.words(heard ?? typed).joined(separator: " ") + " "
        let inside = WordMatch(meant: typed, heard: now, isInside: true)
        let message = now
        // Mostly rewritten or gone: that says nothing about how it was heard.
        guard inside.words > 0, inside.share >= CorrectionWatch.least(of: inside.words) else { return }
        for change in inside.changes {
            // Seen from the message: `meant` is what was typed, `heard` is what stands there now.
            let (was, now) = (change.meant, change.heard)
            if let mine = swapped.first(where: { Mishearing.plain($0.meant) == Mishearing.plain(was) && $0.heard == Mishearing.plain(now) }) {
                // Put back what was heard: this swap was wrong.
                addRight(2, to: mine)
            } else if spoken.contains(" " + TextStats.words(was).joined(separator: " ") + " "), Self.isMishearing(was, now),
                !Self.isHalfDeleted(was, now, isWord: isWord)
            {
                let place = Self.place(of: now, in: message)
                // At the start of a sentence every word has a capital, so that says nothing about this one.
                let isOnlyFirst = place?.hasPrefix(" _ ") == true && was.first?.isUppercase == true && isWord(now.lowercased())
                let meant = isOnlyFirst ? now.prefix(1).lowercased() + now.dropFirst() : now
                add(.init(meant: meant, heard: was), isCertain: false, near: place)
            }
        }
        // What was left alone was probably right.
        cameOutRight(inside.right, weight: 0.2, others: known)
    }

    /// The words on both sides of `part`. nil when it isn't clear where it stands.
    private static func place(of part: String, in text: String) -> String? {
        let words = words(in: text)
        let part = Mishearing.plain(part).split(separator: " ").map(String.init)
        guard !part.isEmpty, words.count >= part.count else { return nil }
        let starts = (0...words.count - part.count).filter { start in words[start..<start + part.count].map(\.plain) == part }
        guard starts.count == 1, let start = starts.first else { return nil }
        let end = start + part.count
        let previous = start > 0 && !words[start - 1].endsSentence ? words[start - 1].plain : ""
        let next = end < words.count && !words[end - 1].endsSentence ? words[end].plain : ""
        return previous + " _ " + next
    }

    private mutating func add(_ change: WordMatch.Change, isCertain: Bool, near place: String? = nil) {
        let one = Mishearing(heard: change.heard, meant: change.meant, isCertain: isCertain)
        guard !one.heard.isEmpty, one.heard != one.meant, !forgotten.contains(one.id), !Self.isTooCommon(one.heard),
            !Self.isNumber(one.heard) || !Self.isNumber(one.meant)
        else { return }
        // Only the capitals differ, and not in a way worth learning: "The" at the start of a line.
        if one.heard == one.meant.lowercased(), one.meant.dropFirst() == one.meant.dropFirst().lowercased() { return }
        if let index = mishearings.firstIndex(where: { $0.id == one.id }) {
            mishearings[index].times += 1
            mishearings[index].isCertain = mishearings[index].isCertain || isCertain
            if let place, mishearings[index].near?.contains(place) != true { mishearings[index].near = ((mishearings[index].near ?? []) + [place]).suffix(12) }
        } else {
            mishearings.append(one)
            mishearings[mishearings.count - 1].near = place.map { [$0] }
            if mishearings.count > Self.limit { mishearings.removeFirst(mishearings.count - Self.limit) }
        }
    }

    private mutating func cameOutRight(_ words: [String], weight: Double, others: [Mishearing] = []) {
        let text = " " + words.map(Mishearing.plain).joined(separator: " ") + " "
        var seen: Set<String> = []
        for one in mishearings + others where text.contains(" \(one.heard) ") && seen.insert(one.id).inserted { addRight(weight, to: one) }
    }

    /// Counts against a pair. One that only the app knows about gets a line of its own here.
    private mutating func addRight(_ weight: Double, to one: Mishearing) {
        if let index = mishearings.firstIndex(where: { $0.id == one.id }) {
            mishearings[index].right += weight
        } else {
            mishearings.append(Mishearing(heard: one.heard, meant: one.meant, times: 0, right: weight, isCertain: false))
        }
    }

    /// The pairs that were really seen, the most frequent first.
    public var learned: [Mishearing] { mishearings.filter { $0.times > 0 }.sorted { ($0.times, $1.heard) > ($1.times, $0.heard) } }

    public mutating func forget(_ one: Mishearing) {
        mishearings.removeAll { $0.id == one.id }
        forgotten.insert(one.id)
    }

    /// Takes out what the lines taught, to learn it anew with another speech engine.
    public mutating func forgetLines() { mishearings.removeAll(where: \.isCertain) }

    /// This memory with another one added: the app keeps one and the keyboard keeps one.
    /// Takes over what a backup has and `known` hasn't, and says how many words that were. What is known
    /// already keeps its own count, and what the user threw out since stays away.
    public mutating func takeOver(_ saved: VoiceMemory, known: VoiceMemory) -> Int {
        let new = saved.mishearings.filter { one in !known.forgotten.contains(one.id) && !known.mishearings.contains { $0.id == one.id } }
        mishearings = Array((mishearings + new).suffix(Self.limit))
        forgotten.formUnion(saved.forgotten.subtracting(known.mishearings.map(\.id)))
        return new.count
    }

    public func merged(with other: VoiceMemory) -> VoiceMemory {
        var all = self
        all.forgotten.formUnion(other.forgotten)
        for one in other.mishearings {
            if let index = all.mishearings.firstIndex(where: { $0.id == one.id }) {
                all.mishearings[index].times += one.times
                all.mishearings[index].right += one.right
                all.mishearings[index].isCertain = all.mishearings[index].isCertain || one.isCertain
                if let near = one.near { all.mishearings[index].near = Array(Set((all.mishearings[index].near ?? []) + near)).sorted() }
            } else {
                all.mishearings.append(one)
            }
        }
        all.mishearings.removeAll { all.forgotten.contains($0.id) }
        return all
    }

    /// Little words come up in every sentence and are misheard at random, so there is nothing to
    /// learn from them.
    static func isTooCommon(_ text: String) -> Bool {
        let words = TextStats.words(text)
        return words.isEmpty || words.allSatisfy { TextStats.stopwords.contains($0) || TextStats.fillers.contains($0) || TextStats.negations.contains($0) || $0.count == 1 }
    }

    /// "Thirty" for "thirteen" would have to be right every time, so numbers are left alone.
    private static func isNumber(_ text: String) -> Bool {
        let parts = Mishearing.plain(text).split(separator: " ").map(String.init)
        let others: Set<String> = [
            "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety", "hundred", "thousand", "half", "quarter", "past", "to", "and",
            "dollars", "o'clock", "first", "second", "third",
        ]
        return !parts.isEmpty && parts.allSatisfy { $0.contains(where: \.isNumber) || TextStats.numberWords[$0] != nil || others.contains($0) }
    }

    static let notMisheard: Set<String> = [
        "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday", "today", "tomorrow", "yesterday", "tonight",
        "january", "february", "march", "april", "june", "july", "august", "september", "october", "november", "december",
    ]

    /// Somebody stopped, or left, in the middle of deleting a word: "tonight" became "toni".
    private static func isHalfDeleted(_ was: String, _ now: String, isWord: (String) -> Bool) -> Bool {
        let (was, now) = (Mishearing.plain(was), Mishearing.plain(now))
        return was != now && was.hasPrefix(now) && (was.count - now.count > 2 || !isWord(now))
    }

    /// A changed word that sounds like the first one was probably misheard. A different number,
    /// day or little word was a change of mind.
    static func isMishearing(_ was: String, _ now: String) -> Bool {
        let (first, second) = (TextStats.words(was), TextStats.words(now))
        guard !first.isEmpty, !second.isEmpty, first != second else { return Mishearing.plain(was) == now.lowercased() && was != now }
        if notMisheard.isSuperset(of: first) && notMisheard.isSuperset(of: second) { return false }
        if isTooCommon(was) || (isTooCommon(now) && !isNumber(now)) { return false }
        return SoundAlike.score(was, now) >= 0.7
    }

    // MARK: Correcting

    /// A word that may have been misheard, where the sentence doesn't settle it.
    public struct Doubt: Sendable, Equatable {
        public var heard: String
        public var meant: String
    }

    public struct Corrected: Sendable, Equatable {
        /// With only the sure ones put right.
        public var text: String
        /// With the likely ones put right too, for when there is no AI to ask.
        public var best: String
        /// What was put right.
        public var swapped: [Mishearing] = []
        /// What only `best` has put right.
        public var likely: [Mishearing] = []
        /// What is left as it was heard, for an AI to decide with the whole sentence.
        public var doubts: [Doubt] = []
    }

    private enum Verdict: Equatable { case swap, leave, doubt(isLikely: Bool) }

    /// Puts right the words that were probably misheard, judged by the words next to them.
    public func correct(_ text: String, sense: WordSense) -> Corrected {
        let words = Self.words(in: text)
        var result = Corrected(text: text, best: text)
        var swaps: [(range: Range<String.Index>, with: String, isSure: Bool)] = []
        let known = Dictionary(grouping: mishearings.filter { $0.times > 0 }, by: \.heard)
        guard !known.isEmpty else { return result }
        // Several words first, so "start load" goes before "load".
        let sizes = Set(known.keys.map { $0.split(separator: " ").count }).sorted(by: >)
        var index = 0
        while index < words.count {
            var step = 1
            for size in sizes where index + size <= words.count {
                let part = words[index..<index + size]
                let heard = part.map(\.plain).joined(separator: " ")
                guard let candidates = known[heard], !part.dropLast().contains(where: \.endsSentence) else { continue }
                let previous = index > 0 && !words[index - 1].endsSentence ? words[index - 1].plain : nil
                let last = words[index + size - 1]
                let next = index + size < words.count && !last.endsSentence ? words[index + size].plain : nil
                let judged = candidates.sorted { $0.times > $1.times }
                    .map { (one: $0, verdict: Self.verdict(on: $0, previous: previous, next: next, sense: sense)) }
                guard let best = judged.first(where: { $0.verdict == .swap }) ?? judged.first(where: { $0.verdict != .leave }) else { continue }
                let range = words[index].range.lowerBound..<last.range.upperBound
                let isCapital = text[range].first?.isUppercase == true && (previous == nil || size > 1)
                let meant = best.one.meant
                let written = isCapital && meant == meant.lowercased() ? meant.prefix(1).uppercased() + meant.dropFirst() : meant
                if best.verdict == .swap {
                    swaps.append((range, written, true))
                    result.swapped.append(best.one)
                } else {
                    if best.verdict == .doubt(isLikely: true) {
                        swaps.append((range, written, false))
                        result.likely.append(best.one)
                    }
                    result.doubts.append(Doubt(heard: heard, meant: meant))
                }
                step = size
                break
            }
            index += step
        }
        for swap in swaps.reversed() {
            result.best.replaceSubrange(swap.range, with: swap.with)
            if swap.isSure { result.text.replaceSubrange(swap.range, with: swap.with) }
        }
        return result
    }

    /// Between the same words as before there is no question. What was put right only once is one
    /// everywhere else.
    private static func verdict(on one: Mishearing, previous: String?, next: String?, sense: WordSense) -> Verdict {
        let verdict = judge(one, previous: previous, next: next, sense: sense)
        let sides = one.right < one.times ? one.sidesKnown(previous, next) : 0
        if sides == 2 { return .swap }
        if one.isCertain || one.times >= 2 || !sense.isWord(one.heard) || verdict == .leave { return verdict }
        return sides == 1 ? (verdict == .swap ? .swap : .doubt(isLikely: true)) : .doubt(isLikely: false)
    }

    /// Tuned on 128 sentences with 24 pairs of words that accents mix up: 1 wrong, 32 in doubt.
    private static func judge(_ one: Mishearing, previous: String?, next: String?, sense: WordSense) -> Verdict {
        let strength = min(2, max(-2, log((one.times + 0.5) / (one.right + 0.5))))
        let forMeant = sense.support(one.meant.lowercased(), previous, next)
        let forHeard: Double
        let parts = one.heard.split(separator: " ").map(String.init)
        if parts.count > 1 {
            // Words that never stand together were one word: "start load".
            forHeard = zip(parts, parts.dropFirst()).map { sense.support($1, $0, nil) }.min() ?? 0
        } else {
            forHeard = sense.support(one.heard, previous, next)
        }
        // Nothing around it speaks for what was heard.
        if forHeard < 0.5 {
            let total = forMeant - forHeard + strength
            return total >= 0.6 ? .swap : (total >= -0.6 ? .doubt(isLikely: false) : .leave)
        }
        let gain = forMeant - forHeard
        if gain >= 3 { return .swap }
        return gain + strength < 0 ? .leave : .doubt(isLikely: gain >= 1.5)
    }

    /// Tells an AI about the words in doubt, after the text it is given. nil when there are none.
    public static func note(for doubts: [Doubt]) -> String? {
        guard !doubts.isEmpty else { return nil }
        let pairs = doubts.map { "\"\($0.heard)\" when this speaker says \"\($0.meant)\"" }.joined(separator: ", and ")
        return "(Speech to text may have written \(pairs). Use whichever word fits the message, and leave this note out.)"
    }

    /// `text` with the words in doubt the way an AI's `answer` has them, so that the answer can be
    /// checked against what was really said.
    public static func settled(_ text: String, doubts: [Doubt], by answer: String) -> String {
        let chosen = chosen(doubts, by: answer).map { DictionaryEntry(term: $0.meant, heardAs: [$0.heard]) }
        return chosen.isEmpty ? text : PersonalDictionary(entries: chosen).apply(to: text)
    }

    /// The doubts an AI's `answer` settled in favour of the other word.
    public static func chosen(_ doubts: [Doubt], by answer: String) -> [Doubt] {
        let answer = " " + TextStats.words(answer).joined(separator: " ") + " "
        func has(_ part: String) -> Bool { answer.contains(" " + TextStats.words(part).joined(separator: " ") + " ") }
        return doubts.filter { has($0.meant) && !has($0.heard) }
    }

    struct Word {
        let plain: String
        let range: Range<String.Index>
        var endsSentence = false
    }

    static func words(in text: String) -> [Word] {
        var result: [Word] = []
        var start: String.Index?
        func isPart(_ character: Character) -> Bool { character.isLetter || character.isNumber || character == "'" || character == "\u{2019}" }
        for index in text.indices {
            if isPart(text[index]) {
                if start == nil { start = index }
            } else {
                if let first = start { result.append(Word(plain: Mishearing.plain(String(text[first..<index])), range: first..<index)) }
                start = nil
                if ".?!\n".contains(text[index]), !result.isEmpty { result[result.count - 1].endsSentence = true }
            }
        }
        if let first = start { result.append(Word(plain: Mishearing.plain(String(text[first...])), range: first..<text.endIndex)) }
        return result
    }
}
