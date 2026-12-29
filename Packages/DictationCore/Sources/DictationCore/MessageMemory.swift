import Foundation

/// A message that was sent, with what was heard for it and what Saywell had made of that.
public struct SentMessage: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    /// As the speech engine heard it, without what was said to Saywell itself. nil when it was typed.
    public var heard: String?
    /// As Saywell had written it, before anybody changed it.
    public var wrote: String?
    public var sent: String
    /// The key of the tone it was written in.
    public var tone: String
    public var times: Int
    public var at: Date

    public init(
        id: UUID = UUID(), heard: String? = nil, wrote: String? = nil, sent: String, tone: String = Tone.clean.key, times: Int = 1,
        at: Date = .now
    ) {
        self.id = id
        self.heard = heard
        self.wrote = wrote
        self.sent = sent
        self.tone = tone
        self.times = times
        self.at = at
    }

    /// Whether it went out the way Saywell had written it. nil when it was typed.
    public var isUnchanged: Bool? { wrote.map { TextStats.words($0) == TextStats.words(sent) } }

    /// Whether the same words may go out like this again. What was added by hand belonged to that one
    /// message: a name, a number, a "not".
    var canRepeat: Bool {
        guard let heard, let wrote, TextStats.negationCount(sent) == TextStats.negationCount(wrote) else { return false }
        let (said, made, now) = (TextStats.contentWords(heard), TextStats.contentWords(wrote), TextStats.contentWords(sent))
        let gone = (said + made).filter { !now.contains($0) }
        guard !gone.contains(where: { $0.contains(where: \.isNumber) }) else { return false }
        for word in now where !said.contains(word) && !made.contains(word) {
            guard !word.contains(where: \.isNumber), gone.contains(where: { SoundAlike.score($0, word) >= 0.6 }) else { return false }
        }
        let kept = made.count { word in now.contains(word) || now.contains { SoundAlike.score($0, word) >= 0.6 } }
        return Double(kept) >= 0.6 * Double(made.count)
    }
}

/// The messages somebody sent. They show how that person writes: what they say, which words they use
/// and how they want it to look. They stay on the device.
public struct MessageMemory: Codable, Sendable, Equatable {
    /// The newest last.
    public private(set) var messages: [SentMessage] = []
    /// How many it learned from, with the ones that have made room since.
    public private(set) var count = 0

    static let limit = 400
    static let longest = 120

    public init() {}

    // MARK: Learning

    /// Takes in a message that was sent. False for what says nothing about how somebody writes: a
    /// command, a number, a long text.
    @discardableResult
    public mutating func learn(_ message: SentMessage) -> Bool {
        var message = message
        message.sent = message.sent.trimmingCharacters(in: .whitespacesAndNewlines)
        let words = TextStats.words(message.sent)
        let isCommand = message.sent.split(whereSeparator: \.isNewline).contains { $0.first { !$0.isWhitespace } == "/" }
        guard (1...Self.longest).contains(words.count), message.sent.contains(where: \.isLetter), !isCommand else { return false }
        // With much else written around the dictation, or little left of it, the two can't be compared.
        if let wrote = message.wrote.map(TextStats.words), 2 * Self.shared(wrote, words) < max(wrote.count, words.count) {
            (message.heard, message.wrote) = (nil, nil)
        }
        count += 1
        let heard = message.heard.map(TextStats.words)
        if let index = messages.lastIndex(where: {
            $0.tone == message.tone && TextStats.words($0.sent) == words && (heard == nil || $0.heard == nil || $0.heard.map(TextStats.words) == heard)
        }) {
            let before = messages.remove(at: index)
            (message.id, message.times) = (before.id, before.times + 1)
            if heard == nil { (message.heard, message.wrote) = (before.heard, before.wrote) }
        }
        messages.append(message)
        if messages.count > Self.limit { messages.removeFirst(messages.count - Self.limit) }
        return true
    }

    /// How many words the two have in common.
    static func shared(_ first: [String], _ second: [String]) -> Int {
        var there = second.reduce(into: [String: Int]()) { $0[$1, default: 0] += 1 }
        return first.count { word in
            guard let left = there[word], left > 0 else { return false }
            there[word] = left - 1
            return true
        }
    }

    // MARK: Using it

    /// What was sent the last time exactly these words were heard, unless something was added by hand.
    public func known(for heard: String, tone: String) -> String? {
        let words = TextStats.words(heard)
        guard words.count >= 3,
            let last = messages.last(where: { message in
                // Taking a text apart takes a moment, so only for the ones that may be it.
                guard message.tone == tone, let said = message.heard, abs(said.count - heard.count) <= 12 else { return false }
                return TextStats.words(said) == words
            })
        else { return nil }
        return last.canRepeat ? last.sent : nil
    }

    /// The messages most like this one, to show an AI. Never one with a number in it, which could end
    /// up in another message.
    public func examples(like text: String, tone: String, most: Int) -> [SentMessage] {
        let words = Set(TextStats.contentWords(text))
        guard !words.isEmpty, most > 0 else { return [] }
        let usable = messages.compactMap { message -> (message: SentMessage, words: Set<String>)? in
            guard message.tone == tone, let heard = message.heard, message.sent.count <= 240, heard.count <= 300,
                !(heard + message.sent).contains(where: \.isNumber), TextStats.words(message.sent).count >= 4
            else { return nil }
            return (message, Set(TextStats.contentWords(heard) + TextStats.contentWords(message.sent)))
        }
        // A word that is in every message says little about any of them.
        var counts: [String: Int] = [:]
        for one in usable { for word in one.words { counts[word, default: 0] += 1 } }
        func weight(_ word: String) -> Double { 0.1 + log(Double(usable.count + 1) / Double((counts[word] ?? 0) + 1)) }
        let all: Double = words.reduce(0) { $0 + weight($1) }
        var found: [(message: SentMessage, score: Double)] = []
        for one in usable {
            let same: Double = words.intersection(one.words).reduce(0) { $0 + weight($1) }
            // What was put right by hand teaches the most.
            let score = same / all * (one.message.isUnchanged == false ? 1.2 : 1)
            if score >= 0.25 { found.append((one.message, score)) }
        }
        // One with something added by hand would teach the AI to add things too.
        return Array(found.sorted { $0.score > $1.score }.lazy.map(\.message).filter(\.canRepeat).prefix(most))
    }

    /// Tells an AI how this person writes, ahead of the text it is given. nil when there is nothing to tell.
    public static func note(examples: [SentMessage], names: [String] = []) -> String? {
        var parts: [String] = []
        if !examples.isEmpty {
            let shown = examples.map { "Said: \(OneLine.flatten($0.heard ?? $0.sent))\nSent: \(OneLine.flatten($0.sent))" }
            parts.append(
                "Messages this person sent before, only to show how they write. Take nothing from them into the new message.\n"
                    + shown.joined(separator: "\n"))
        }
        if !names.isEmpty { parts.append("Names this person uses: \(names.joined(separator: ", ")).") }
        return parts.isEmpty ? nil : parts.joined(separator: "\n\n")
    }

    /// What was sent again and again, the most often first.
    public var often: [SentMessage] {
        messages.filter { $0.times >= 3 && TextStats.words($0.sent).count >= 3 && !$0.sent.contains("{") }
            .sorted { ($0.times, $0.at) > ($1.times, $1.at) }.prefix(12).map(\.self)
    }

    /// Of the last dictated messages, how many went out the way Saywell wrote them.
    public func unchanged(ofLast most: Int = 20) -> (good: Int, all: Int) {
        let last = messages.compactMap(\.isUnchanged).suffix(most)
        return (last.count { $0 }, last.count)
    }

    // MARK: Keeping it

    public mutating func forget(_ id: UUID) { messages.removeAll { $0.id == id } }

    /// Takes over what a backup has and this one hasn't, and says how many that were.
    public mutating func takeOver(_ saved: MessageMemory) -> Int {
        let known = Set(messages.map(\.id))
        let new = saved.messages.filter { !known.contains($0.id) }
        messages = Array((messages + new).sorted { $0.at < $1.at }.suffix(Self.limit))
        count = max(count, saved.count, messages.count)
        return new.count
    }
}
