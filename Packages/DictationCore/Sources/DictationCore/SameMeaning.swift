import Foundation

/// Whether a rewrite still says what was said, in the things a model must never change: whether
/// something is so or not, the numbers, the names, and that it is the speaker's own message and
/// not an answer to it. People send the text without reading it again, so when in doubt the answer
/// is no, and their own words are typed.
enum SameMeaning {
    /// `mayLeaveOut` is for the tone that makes a message shorter.
    static func isKept(said: String, written: String, mayLeaveOut: Bool = false) -> Bool {
        let (said, written) = (plain(said), plain(written))
        return !isRefusal(written, said: said) && !isAnswer(written, to: said)
            && deniesAlike(said: said, written: written)
            && numbersMatch(said: said, written: written, mayLeaveOut: mayLeaveOut)
            && newNames(in: written, said: said).isEmpty
            && (mayLeaveOut || !isCutShort(written, said: said))
    }

    private static func plain(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{2019}", with: "'").replacingOccurrences(of: "\u{2018}", with: "'")
    }

    // MARK: An answer in place of a rewrite

    /// "I'm sorry, but I can't assist with that."
    private static func isRefusal(_ written: String, said: String) -> Bool {
        let own = Set(TextStats.words(said))
        if written.matches(#"(?i)\b(?:can'?t|cannot|can not|unable to|won'?t|not able to) (?:assist|help|comply|fulfil?l)\b"#),
            own.isDisjoint(with: ["assist", "assistance", "help", "comply", "fulfil", "fulfill"])
        {
            return true
        }
        return ["as an ai", "language model", "an ai assistant"].contains {
            written.lowercased().contains($0) && !said.lowercased().contains($0)
        }
    }

    private static let request = [
        "please", "inform", "tell", "know", "ask", "confirm", "clarify", "advise", "share", "provide", "wondering",
    ]
    private static let agreement: Set<String> = [
        "yes", "no", "yeah", "yep", "yea", "ya", "yup", "nope", "nah", "sure", "ok", "okay", "course", "certainly",
        "absolutely", "definitely", "alright", "right", "fine", "cool", "deal", "correct",
    ]

    /// "Where are you?" must come back as a question, and "Are you coming?" not as "Yes, I am."
    private static func isAnswer(_ written: String, to said: String) -> Bool {
        let own = TextStats.words(said)
        let words = TextStats.words(written)
        if let first = words.first, ["yes", "no", "yeah", "certainly", "absolutely"].contains(first), agreement.isDisjoint(with: own) {
            return true
        }
        // Only a real question: "when you come, call me" isn't one, and "how are you" is a greeting.
        let question =
            #"(?i)^\W*(?:\w+\W+){0,3}?(where|what|when|who|why|how|which)(?:'s|'re| is| are| was| were| do| does| did| can| could| will| would| should| time| much| many| long| far| come)\b(?<!how are)(?<!how is)(?<!what's)"#
        guard !written.contains("?"), let asked = said.group(1, of: question)?.lowercased() else { return false }
        return !words.contains(asked) && !request.contains(where: words.contains)
    }

    // MARK: Yes or no

    private static let denials: Set<String> = TextStats.negations.union([
        "nowhere", "neither", "nor", "unable", "without", "cant", "dont", "wont", "didnt", "doesnt", "isnt", "arent", "wasnt",
        "werent", "havent", "hasnt", "hadnt", "couldnt", "shouldnt", "wouldnt", "aint",
    ])
    /// Words that can say the same as a "not": "I refuse" for "I won't".
    private static let nearDenials: Set<String> = [
        "refuse", "refuses", "refused", "decline", "declined", "impossible", "unavailable", "unaware", "unsure", "uncertain",
        "unclear", "incorrect", "wrong", "lack", "lacks", "lacking", "broken", "faulty", "malfunctioning", "absent", "away",
        "fail", "fails", "failed", "failing", "hardly", "barely", "stop", "stopped", "avoid", "refrain", "forbidden",
        "prohibited", "unless", "unfortunately", "regret", "late", "delayed", "unfinished", "incomplete", "missing", "false",
        "rejected", "cancel", "cancelled", "canceled", "dislike", "rarely", "seldom", "still", "yet", "only", "out",
    ]
    /// Phrases with a "not" or a "no" that deny nothing, so they may come and go: "don't forget" is
    /// "remember", and the "no" in "at five, no, six" belongs to a correction.
    private static let idle = [
        #"\bcan(?:'t|not|t| not) wait\b"#, #"\bwhy (?:don'?t|not)\b"#, #"\b(?:do not|don'?t) (?:hesitate|forget|worry|mind)\b"#,
        #"\b(?:isn|aren|don|doesn|won|can|couldn|wouldn|didn)'?t (?:it|you|we|they|he|she)\b"#,
        #"\bno (?:problem|doubt|later than|wait|worries|matter|objections?)\b"#, #"\b(?:if|or|whether or) not\b"#, #"\bnot only\b"#,
        #"\bno,? (?=\d|(?:two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|i mean|sorry|actually|make (?:it|that))\b)"#,
    ]

    private static func deniesAlike(said: String, written: String) -> Bool {
        func count(_ text: String) -> (sure: Int, near: Int) {
            let words = TextStats.words(idle.reduce(text.lowercased()) { $0.dropping($1) })
            return (words.filter(denials.contains).count, words.filter(nearDenials.contains).count)
        }
        let (before, after) = (count(said), count(written))
        // Everything that was denied is now so, or the other way round.
        if before.sure > 0, after.sure == 0, after.near <= before.near { return false }
        return !(after.sure > 0 && before.sure == 0 && before.near == 0)
    }

    // MARK: Numbers

    /// The numbers in a text. Those in `sure` have to come back. `loose` ones, such as "both" or
    /// "half", only explain a number on the other side.
    private struct Numbers {
        var sure: Set<Int> = []
        var loose: Set<Int> = [0, 1]
        /// All digits in a row, for phone numbers and years said in pieces.
        var digits = ""

        func knows(_ other: Numbers) -> Bool {
            if digits == other.digits { return true }
            return other.sure.allSatisfy { sure.contains($0) || loose.contains($0) || ($0 > 99 && digits.contains(String($0))) }
        }

        private static let small = [
            "zero": 0, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9,
            "ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16,
            "seventeen": 17, "eighteen": 18, "nineteen": 19,
        ]
        private static let tens = [
            "twenty": 20, "thirty": 30, "forty": 40, "fourty": 40, "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90,
        ]
        private static let looseWords: [String: [Int]] = [
            "first": [1], "once": [1], "second": [2], "both": [2], "couple": [2], "pair": [2], "twice": [2], "double": [2],
            "half": [30, 2], "third": [3], "triple": [3], "quarter": [15, 45, 4], "fourth": [4], "fifth": [5], "sixth": [6],
            "seventh": [7], "eighth": [8], "ninth": [9], "tenth": [10], "dozen": [12], "noon": [12], "midday": [12], "midnight": [12],
        ]
        private enum Last { case none, small, tens, big }

        init(_ text: String) {
            var (total, part, last) = (0, 0, Last.none)
            func close(_ numbers: inout Numbers) {
                if last != .none { numbers.add(total + part) }
                (total, part, last) = (0, 0, .none)
            }
            let joined = text.lowercased().replacing(#"(?<=\d),(?=\d{3}\b)"#, with: "")
            for token in joined.split(whereSeparator: { !($0.isLetter || $0.isNumber || $0 == "'") }).map(String.init) {
                if let digits = token.group(1, of: #"^(\d+)(?:k|am|pm|st|nd|rd|th|h|hrs?|mins?|kg|km|x|s|usd)?$"#) {
                    close(&self)
                    guard let value = Int(digits), digits.count < 10 else {
                        self.digits += digits
                        continue
                    }
                    if digits.hasPrefix("0"), digits.count > 1 {
                        self.digits += digits
                    } else {
                        (part, last) = (value, .small)
                    }
                    if token.hasSuffix("k") { (total, part, last) = (value * 1000, 0, .big) }
                } else if let value = Self.small[token] {
                    if last == .big || (last == .tens && (1...9).contains(value)) { part += value } else { close(&self); part = value }
                    last = .small
                } else if let value = Self.tens[token] {
                    if last == .big { part += value } else { close(&self); part = value }
                    last = .tens
                } else if token == "hundred" {
                    (part, last) = (max(part, 1) * 100, .big)
                } else if token == "thousand" || token == "grand" || token == "million" {
                    guard part < 1_000_000 else { continue }
                    (total, part, last) = (total + max(part, 1) * (token == "million" ? 1_000_000 : 1000), 0, .big)
                } else if token == "and", last == .big {
                    continue
                } else {
                    close(&self)
                    loose.formUnion(Self.looseWords[token] ?? [])
                }
            }
            close(&self)
        }

        private mutating func add(_ value: Int) {
            digits += String(value)
            if value > 1 { sure.insert(value) }
        }
    }

    private static func numbersMatch(said: String, written: String, mayLeaveOut: Bool) -> Bool {
        let (before, after) = (Numbers(said), Numbers(written))
        guard before.knows(after) else { return false }
        // "At five, no, six" loses its five on purpose.
        let isCorrected = TextStats.hasCorrectionMarker(said) || said.matches(#"(?i)\bno\b"#)
        return mayLeaveOut || isCorrected || after.knows(before)
    }

    // MARK: Names and length

    /// Words with a capital inside a sentence that weren't said: "I'll meet John" for "I'll meet him".
    private static func newNames(in written: String, said: String) -> [String] {
        let own = TextStats.words(said)
        let titles: Set<String> = ["sir", "madam", "mr", "mrs", "ms", "dr", "mother", "father", "mom", "mum", "dad", "god"]
        return written.groups(1, of: #"(?<=[a-z0-9,;] )([A-Z][a-z]+)"#).map { $0.lowercased() }.filter { name in
            // "Hello, Could you": only an odd capital.
            guard !TextStats.contentWords(name).isEmpty else { return false }
            // "Saturday" for "sat" and "WhatsApp" for "whats app" were said.
            return !titles.contains(name) && !own.contains { $0 == name || ($0.count >= 3 && name.hasPrefix($0.prefix(3))) }
        }
    }

    /// Half of a long message is gone.
    private static func isCutShort(_ written: String, said: String) -> Bool {
        let before = TextStats.words(said).count
        return before >= 16 && TextStats.words(written).count * 2 < before
    }
}

extension String {
    fileprivate func matches(_ pattern: String) -> Bool { range(of: pattern, options: .regularExpression) != nil }
    fileprivate func dropping(_ pattern: String) -> String { replacing(pattern, with: " ") }
    fileprivate func replacing(_ pattern: String, with text: String) -> String {
        replacingOccurrences(of: pattern, with: text, options: .regularExpression)
    }

    fileprivate func groups(_ number: Int, of pattern: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        return regex.matches(in: self, range: NSRange(startIndex..., in: self)).compactMap {
            Range($0.range(at: number), in: self).map { String(self[$0]) }
        }
    }
    fileprivate func group(_ number: Int, of pattern: String) -> String? { groups(number, of: pattern).first }
}
