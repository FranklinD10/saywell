import Foundation

/// The words one person uses, and which of them stand together, counted in the messages they sent and in
/// the ones they keep as macros.
public struct OwnLanguage: Sendable {
    public static let none = OwnLanguage(MessageMemory())

    private struct OwnWord {
        let word: String
        let count: Int
        let sound: SoundAlike.Code
    }

    private var counts: [String: Int] = [:]
    private var pairs: [String: Int] = [:]
    private var words: [OwnWord] = []
    /// What came after a word, the most frequent first.
    private var followers: [String: [String]] = [:]
    /// How a word is written that has a capital of its own.
    private var written: [String: String] = [:]
    private let size: Int

    /// `before` is what was made of these messages earlier, which saves most of the work.
    public init(_ memory: MessageMemory, texts: [String] = [], before: OwnLanguage? = nil) {
        size = memory.messages.count + texts.count
        var capitals: [String: (own: Int, all: Int, form: String)] = [:]
        for (text, weight) in memory.messages.map({ ($0.sent, min($0.times, 3)) }) + texts.map({ ($0, 1) }) {
            var previous: String?
            for word in VoiceMemory.words(in: text) {
                let form = String(text[word.range])
                counts[word.plain, default: 0] += weight
                if let previous {
                    pairs[previous + " " + word.plain, default: 0] += weight
                    // The first word of a sentence has a capital anyway.
                    var seen = capitals[word.plain] ?? (0, 0, form)
                    seen.all += 1
                    if form != form.lowercased(), !form.contains(where: \.isNumber) { (seen.own, seen.form) = (seen.own + 1, form) }
                    capitals[word.plain] = seen
                }
                previous = word.endsSentence ? nil : word.plain
            }
        }
        for (word, seen) in capitals where 2 * seen.own > seen.all && word.count >= 2 && !word.hasPrefix("i'") { written[word] = seen.form }
        let sounds = Dictionary(uniqueKeysWithValues: (before?.words ?? []).map { ($0.word, $0.sound) })
        words = counts.filter { $0.key.count >= 3 && $0.key.allSatisfy(\.isLetter) && !TextStats.stopwords.contains($0.key) }
            .map { OwnWord(word: $0.key, count: $0.value, sound: sounds[$0.key] ?? SoundAlike.Code($0.key)) }
            .sorted { ($0.count, $1.word) > ($1.count, $0.word) }
        for (pair, count) in pairs.sorted(by: { ($0.value, $1.key) > ($1.value, $0.key) }) where count >= 2 {
            let parts = pair.split(separator: " ").map(String.init)
            if parts.count == 2, (followers[parts[0]]?.count ?? 0) < 4 { followers[parts[0], default: []].append(parts[1]) }
        }
    }

    // MARK: Hearing

    /// Words this person never uses that sound like one they do use, where that one also fits next to
    /// the words around it. An AI decides, with the whole message. Measured on 329 messages with the
    /// mix-ups of accents: it finds a third of them after 60 messages and half after 150.
    public func doubts(in text: String, sense: WordSense, besides known: [String] = []) -> [VoiceMemory.Doubt] {
        guard size >= 5 else { return [] }
        let there = VoiceMemory.words(in: text)
        let least = size < 60 ? 1 : 2
        var found: [(doubt: VoiceMemory.Doubt, score: Double)] = []
        for (index, word) in there.enumerated() {
            let heard = word.plain
            guard heard.count >= 3, counts[heard] == nil, heard.allSatisfy(\.isLetter), !TextStats.stopwords.contains(heard),
                TextStats.numberWords[heard] == nil, !VoiceMemory.notMisheard.contains(heard), !known.contains(heard),
                !found.contains(where: { $0.doubt.heard == heard })
            else { continue }
            let previous = index > 0 && !there[index - 1].endsSentence ? there[index - 1].plain : nil
            let next = index + 1 < there.count && !word.endsSentence ? there[index + 1].plain : nil
            let sound = SoundAlike.Code(heard)
            let forHeard = sense.support(heard, previous, next)
            var best: (word: String, score: Double)?
            for own in words where own.count >= least && abs(own.sound.sounds.count - sound.sounds.count) <= 2 {
                let alike = SoundAlike.score(own.sound, sound, atLeast: 0.8)
                guard alike > 0, !Self.isSameWord(own.word, heard), TextStats.numberWords[own.word] == nil, !VoiceMemory.notMisheard.contains(own.word) else { continue }
                let together = (previous.flatMap { pairs[$0 + " " + own.word] } ?? 0) + (next.flatMap { pairs[own.word + " " + $0] } ?? 0)
                let gain = min(6, max(-6, sense.support(own.word, previous, next) - forHeard))
                let score = 4 * alike + 1.2 * log(1 + 2 * Double(together)) + 0.4 * log(Double(own.count)) + 0.5 * gain
                if score >= 4.5, score > best?.score ?? 0 { best = (own.word, score) }
            }
            if let best { found.append((.init(heard: heard, meant: written[best.word] ?? best.word), best.score)) }
        }
        return found.sorted { $0.score > $1.score }.prefix(3).map(\.doubt)
    }

    /// "Report" and "reports" sound alike too, and both are right in their own place.
    private static func isSameWord(_ first: String, _ second: String) -> Bool {
        let (short, long) = first.count < second.count ? (first, second) : (second, first)
        let stem = short.count > 3 && "ey".contains(short.last ?? " ") ? String(short.dropLast()) : short
        return long.hasPrefix(stem) && long.count - stem.count <= 3
    }

    // MARK: Writing

    /// Names and words with a capital of their own, the most used first.
    public var names: [String] { words.compactMap { written[$0.word] } }

    /// How this person writes a word: "Grove", not "grove".
    public func form(of word: String) -> String { written[word.lowercased()] ?? word }

    /// A word they use often is no typing mistake.
    public func uses(_ word: String) -> Bool { (counts[word.lowercased()] ?? 0) >= 3 }

    /// What they mostly write after a word.
    public func next(after previous: String, most: Int) -> [String] {
        (followers[Mishearing.plain(previous)] ?? []).prefix(most).map(form)
    }

    /// Their words that start like this, the ones that go with the word before it first.
    public func completions(of start: String, after previous: String?, most: Int) -> [String] {
        let start = Mishearing.plain(start)
        guard start.count >= 2 else { return [] }
        let found = words.filter { $0.count >= 2 && $0.word.count > start.count && $0.word.hasPrefix(start) }
        func together(_ word: String) -> Int { previous.flatMap { pairs[Mishearing.plain($0) + " " + word] } ?? 0 }
        return found.sorted { (together($0.word), $0.count, $1.word) > (together($1.word), $1.count, $0.word) }.prefix(most).map { form(of: $0.word) }
    }
}
