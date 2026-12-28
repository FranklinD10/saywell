import Foundation

/// Whether a rewrite still says what was said, in the things a model must never change: whether
/// something is so or not, the numbers, the names, and that it is the speaker's own message and
/// not an answer to it. People send the text without reading it again, so when in doubt the answer
/// is no, and their own words are typed.
enum SameMeaning {
    /// `mayLeaveOut` is for the tone that makes a message shorter. What the user put into a `tone` of
    /// their own may be in the text without having been said, but a number or a time only when the
    /// description asks for it: the price in its example belongs to the example.
    static func isKept(said: String, written: String, mayLeaveOut: Bool = false, tone: OwnTone? = nil) -> Bool {
        let (said, written) = (plain(said), plain(written))
        let asked = tone.map { said + "\n" + plain($0.name + "\n" + $0.how) } ?? said
        let shown = tone.map { asked + "\n" + plain($0.added) } ?? said
        return !isRefusal(written, said: said) && !isAnswer(written, to: said)
            && deniesAlike(said: said, written: written)
            && numbersMatch(said: said, written: written, mayLeaveOut: mayLeaveOut, known: asked)
            && newNames(in: written, said: shown).isEmpty && !namesNewTime(written, said: asked)
            && (mayLeaveOut || tone != nil || !isCutShort(written, said: said))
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

    /// A real question at the start: "when you come, call me" isn't one.
    private static let question: String = {
        let address = "hey|hi|hello|yo|ok|okay|so|um|uh|and|but|well|please|good|morning|afternoon|evening|bro|brother|man|sir|madam|boss|guys|dude|my|friend"
        let verbs = "is|are|was|were|do|does|did|can|could|will|would|should|has|have|time|much|many|long|far|come|you|u|we|they"
        return #"(?i)^\W*(?:(?:"# + address + #")\W+){0,4}(where|what|when|who|why|how|which)(?:'s|'re| (?:"# + verbs + #")|(?<=who) \w+)\b"#
    }()

    /// "Where are you?" must come back as a question, and "Are you coming?" not as "Yes, I am."
    private static func isAnswer(_ written: String, to said: String) -> Bool {
        let own = TextStats.words(said)
        let words = TextStats.words(written)
        if let first = words.first, ["yes", "no", "yeah", "certainly", "absolutely"].contains(first), agreement.isDisjoint(with: own) {
            return true
        }
        guard !written.contains("?"), let asked = said.group(1, of: question)?.lowercased() else { return false }
        // Asking how somebody is may turn into a good wish.
        if said.matches(#"(?i)\bhow (?:are|r|is|was|have|you|u|do)\b|\bwhat'?s (?:up|good|going on)\b|\bwhen (?:you|u|we|they)\b"#) { return false }
        return !words.contains(asked) && !request.contains(where: words.contains)
    }

    // MARK: Yes or no

    private static let nots: Set<String> = TextStats.negations.union([
        "cant", "dont", "wont", "didnt", "doesnt", "isnt", "arent", "wasnt", "werent", "havent", "hasnt", "hadnt", "couldnt",
        "shouldnt", "wouldnt", "aint",
    ])
    private static let denials = nots.union(["nowhere", "neither", "nor", "unable", "without"])
    /// Words that can say the same as a "not": "I refuse" for "I won't".
    private static let nearDenials: Set<String> = [
        "refuse", "refuses", "refused", "decline", "declined", "impossible", "unavailable", "unaware", "unsure", "uncertain",
        "unclear", "incorrect", "wrong", "lack", "lacks", "lacking", "broken", "faulty", "malfunctioning", "absent", "away",
        "fail", "fails", "failed", "failing", "hardly", "barely", "stop", "stopped", "avoid", "refrain", "forbidden",
        "prohibited", "unless", "unfortunately", "regret", "late", "delayed", "unfinished", "incomplete", "missing", "false",
        "rejected", "cancel", "cancelled", "canceled", "dislike", "rarely", "seldom", "still", "yet", "only", "out", "remains",
        "unnecessary", "unacceptable", "unfair", "disagree", "empty", "closed", "miss", "missed",
    ]
    /// A "no" that denies nothing: the one in "at five, no, six" belongs to a correction.
    private static let idle = [
        #"\bno (?:later than|wait)\b"#, #"\b(?:if|or|whether or) not\b"#, #"\bnot only\b"#,
        #"\bno,? (?=\d|(?:two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|i mean|sorry|actually|make (?:it|that))\b)"#,
    ]
    /// Phrases that can be said with a "not" and without one: "don't forget" is "remember", and
    /// "why don't you come" is "would you like to come".
    private static let either = [
        #"\bcan(?:'t|not|t| not) wait\b"#, #"\bwhy (?:don'?t|not)\b"#, #"\b(?:do not|don'?t) (?:hesitate|forget|worry|mind)\b"#,
        #"\b(?:isn|aren|don|doesn|won|can|couldn|wouldn|didn|haven|hasn|wasn)'?t (?:it|you|u|we|they|he|she|i)\b"#,
        #"\bno (?:problem|doubt|worries|matter|objections?|need)\b"#,
    ]
    /// A "no" on its own, not one that belongs to the next word as in "no food".
    private static let answeringNo: String = {
        let next = "i|i'm|im|i'll|ill|i've|ive|it|it's|its|we|we're|you|u|he|she|they|the|a|this|that|that's|thats|these|those|at|on|in|to|my|your|our"
            + "|is|are|was|do|don't|dont|did|didn't|didnt|can|can't|cant|will|won't|wont|not|never|just|let|lets|let's|make|please|sorry|wait|actually"
            + "|thanks|thank|sir|madam|bro|brother|man|boss|dude|friend"
        return #"\b(?:no|nah|nope)\b(?=\s*(?:[,.!?;:]|$)|\s+(?:"# + next + #")\b)"#
    }()
    /// Words that a "not" in front turns around, and what may stand in between: "don't be late".
    private static let turnable: Set<String> = [
        "late", "wrong", "fail", "failed", "stop", "stopped", "miss", "missed", "refuse", "broken", "alone", "without", "away",
        "delayed", "cancel", "avoid", "lack", "impossible", "false",
    ]
    private static let between: Set<String> = [
        "be", "to", "going", "gonna", "get", "being", "been", "so", "too", "very", "it", "me", "us", "you", "that", "this", "a", "the",
        "ever", "have", "do", "want", "just", "let",
    ]

    private struct Denials {
        var sure = 0
        var near = 0
        /// It starts with a "no" of its own.
        var saysNo = false
        var turned: Set<String> = []
        /// The word that each "not" belongs to.
        var denied: Set<String> = []
        let words: [String]

        init(_ original: String) {
            var text = idle.reduce(original.lowercased()) { $0.dropping($1) }
            for phrase in either {
                near += text.groups(0, of: phrase).count
                text = text.dropping(phrase)
            }
            if let start = text.range(of: answeringNo, options: .regularExpression)?.lowerBound {
                saysNo = TextStats.words(String(text[..<start])).count <= 2
                text = text.dropping(answeringNo)
            }
            let all = TextStats.words(text)
            words = TextStats.words(original)
            var used: Set<Int> = []
            for index in all.indices where denials.contains(all[index]) || all[index] == "avoid" {
                guard !used.contains(index), let next = all[(index + 1)...].firstIndex(where: { !between.contains($0) }), next - index < 7,
                    turnable.contains(all[next])
                else { continue }
                turned.insert(all[next])
                used.formUnion([index, next])
            }
            for index in all.indices where !used.contains(index) {
                if denials.contains(all[index]) { sure += 1 } else if nearDenials.contains(all[index]) { near += 1 }
            }
            for index in all.indices where nots.contains(all[index]) {
                // "I don't think he's coming" says the same as "I think he's not coming".
                let next = all[(index + 1)...].first {
                    !TextStats.stopwords.contains($0) && !TextStats.fillers.contains($0) && !Self.opinions.contains($0)
                }
                if let next { denied.insert(next) }
            }
        }

        private static let opinions: Set<String> = [
            "think", "thinks", "believe", "feel", "suppose", "guess", "expect", "seem", "seems", "look", "looks", "want", "wants", "really",
        ]
        private static let turns: Set<String> = ["but", "because", "although", "though"]

        /// The word stands there with no "not" or the like around it, in its own part of the sentence.
        func states(_ word: String) -> Bool {
            func isDenial(_ word: String) -> Bool { denials.contains(word) || nearDenials.contains(word) }
            let places = words.indices.filter { words[$0] == word }
            return !places.isEmpty && !places.contains { place in
                words[max(0, place - 6)...place].reversed().prefix { !Self.turns.contains($0) }.contains(where: isDenial)
                    || words[place...min(words.count - 1, place + 3)].prefix { !Self.turns.contains($0) && $0 != "and" && $0 != "so" }.contains(where: isDenial)
            }
        }
    }

    private static func deniesAlike(said: String, written: String) -> Bool {
        let (before, after) = (Denials(said), Denials(written))
        // "Don't be late" may become "be on time", but not "be late".
        if before.turned.contains(where: { after.words.contains($0) && !after.turned.contains($0) }) { return false }
        if after.turned.contains(where: { before.words.contains($0) && !before.turned.contains($0) }) { return false }
        // "I'm not coming and I don't care" can't be "I'm coming, and I don't care".
        if before.denied.contains(where: after.states) || after.denied.contains(where: before.states) { return false }
        // Everything that was denied is now so, or the other way round.
        if before.sure > 0, after.sure == 0 { return after.near > before.near || after.saysNo }
        if after.sure > 0, before.sure == 0 { return before.near > 0 || before.saysNo || !before.turned.isEmpty }
        return !(after.saysNo && !before.saysNo && before.sure == 0)
    }

    // MARK: Numbers

    /// The numbers in a text. Those in `sure` have to come back. `loose` ones, such as "both" or
    /// "half", only explain a number on the other side.
    private struct Numbers {
        var sure: Set<Int> = []
        var loose: Set<Int> = [0, 1]
        /// All digits in a row, for phone numbers and years said in pieces.
        var digits = ""
        /// Phone numbers and the like, digit for digit.
        var long: Set<String> = []

        func knows(_ other: Numbers) -> Bool {
            if digits == other.digits { return true }
            return other.long.allSatisfy(digits.contains) && other.sure.allSatisfy { sure.contains($0) || loose.contains($0) || ($0 > 99 && digits.contains(String($0))) }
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
        /// The words that numbers are said with.
        static let spoken = Set(small.keys).union(tens.keys).union(["oh", "double", "triple", "hundred", "thousand", "million"])
        private enum Last { case none, small, tens, big }

        init(_ text: String) {
            if text.matches(#"(?i)\b(?:100|hundred) ?(?:percent\b|%)"#) { loose.insert(100) }
            var (total, part, last) = (0, 0, Last.none)
            func close(_ numbers: inout Numbers) {
                if last != .none { numbers.add(total + part) }
                (total, part, last) = (0, 0, .none)
            }
            var repeats = 1
            for token in Self.evened(text).split(whereSeparator: { !($0.isLetter || $0.isNumber || $0 == "'") }).map(String.init) {
                // "Oh seven double seven" is how people say a phone number.
                if let times = ["double": 2, "triple": 3][token] {
                    close(&self)
                    loose.insert(times)
                    repeats = times
                    continue
                }
                if repeats > 1, let value = Self.small[token] ?? Int(token), (0...9).contains(value) {
                    digits += String(repeating: String(value), count: repeats)
                    loose.insert(value)
                    repeats = 1
                    continue
                }
                repeats = 1
                if token == "oh" || token == "o" {
                    close(&self)
                    digits += "0"
                } else if let digits = token.group(1, of: #"^(\d+)(?:k|am|pm|st|nd|rd|th|h|hrs?|mins?|kg|km|x|s|usd)?$"#) {
                    close(&self)
                    if digits.count > 3, digits.hasPrefix("0") || digits.count > 9 { long.insert(digits) }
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
                    // A speech engine can repeat a word many times over noise.
                    guard part < 1_000_000 else { continue }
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

        /// Different ways to write one number made the same: "1.5 million", "quarter to eight".
        private static func evened(_ text: String) -> String {
            var text = text.lowercased().replacing(#"(?<=\d),(?=\d{3}\b)"#, with: "")
                .replacing(#"\b(?:100|(?:a |one )?hundred) ?(?:percent\b|%)"#, with: " ")
            let figure = "(\\d+|" + small.keys.joined(separator: "|") + ")"
            func number(_ word: String) -> Int { min(Int(word) ?? small[word] ?? 0, 1_000_000_000) }
            while let parts = text.pieces(of: #"\b"# + figure + " point " + figure + #"\b"#) {
                text.replaceSubrange(parts.range, with: "\(number(parts[1])).\(number(parts[2]))")
            }
            while let parts = text.pieces(of: #"\b(\d+)\.(\d+) ?(k|thousand|grand|m|mil|million)\b"#),
                let value = Double("\(parts[1]).\(parts[2])")
            {
                text.replaceSubrange(parts.range, with: String(Int(min(1e15, value * (parts[3].hasPrefix("m") ? 1_000_000 : 1000)).rounded())))
            }
            // The time it is, as a clock shows it.
            while let parts = text.pieces(of: #"\b(?:a )?(quarter|half|(?:\d{1,2}|five|ten|twenty) minutes?) (to|before|past|after) "# + figure + #"\b"#) {
                let first = parts[1].split(separator: " ")[0]
                let minutes = first == "quarter" ? 15 : (first == "half" ? 30 : (first == "twenty" ? 20 : number(String(first))))
                let isBefore = parts[2] == "to" || parts[2] == "before"
                let hour = isBefore ? (number(parts[3]) + 10) % 12 + 1 : number(parts[3])
                text.replaceSubrange(parts.range, with: "\(hour):\(isBefore ? 60 - minutes : minutes)")
            }
            return text
        }

        private mutating func add(_ value: Int) {
            digits += String(value)
            if value > 1 { sure.insert(value) }
        }
    }

    static func numbersMatch(said: String, written: String, mayLeaveOut: Bool = false, known: String? = nil) -> Bool {
        let (before, after) = (Numbers(said), Numbers(written))
        guard before.knows(after) || (known.map { $0 != said && Numbers($0).knows(after) } ?? false) else { return false }
        // "At five, no, six" loses its five on purpose.
        let isCorrected = TextStats.hasCorrectionMarker(said) || said.matches(#"(?i)\bno\b"#)
        return mayLeaveOut || isCorrected || after.knows(before)
    }

    // MARK: Names and length

    /// Words with a capital inside a sentence that weren't said: "I'll meet John" for "I'll meet him".
    private static func newNames(in written: String, said: String) -> [String] {
        let own = TextStats.words(said)
        let titles: Set<String> = ["sir", "madam", "mr", "mrs", "ms", "dr", "mother", "father", "mom", "mum", "dad", "god"]
        return written.groups(1, of: #"(?<=[a-z0-9,;] )([A-Z][a-z]+(?: (?:of )?[A-Z][a-z]+)*)"#).flatMap { name -> [String] in
            let parts = name.split(separator: " ").map { $0.lowercased() }
            // "The United States" for "the US".
            if parts.count > 1, own.contains(parts.filter { $0 != "of" }.compactMap(\.first).map(String.init).joined()) { return [] }
            return parts
        }.filter { name in
            // "Hello, Could you": only an odd capital.
            guard !TextStats.contentWords(name).isEmpty else { return false }
            // "Saturday" for "sat" and "WhatsApp" for "whats app" were said.
            return !titles.contains(name) && !wasSaid(name, in: own) && !own.contains { $0.count >= 3 && name.hasPrefix($0.prefix(3)) }
        }
    }

    /// Also true when the word was only spelled wrong, as "wensday" is when a typed text gets fixed.
    private static func wasSaid(_ word: String, in own: [String]) -> Bool {
        own.contains { mine in
            if mine == word { return true }
            guard mine.count >= 4, word.count >= 4, !VoiceMemory.notMisheard.contains(mine) else { return false }
            return typingMistakes(from: Array(mine), to: Array(word)) <= (max(mine.count, word.count) >= 8 ? 2 : 1)
        }
    }

    /// Letters to add, drop, change or put in the other order.
    private static func typingMistakes(from first: [Character], to second: [Character]) -> Int {
        guard abs(first.count - second.count) <= 2 else { return .max }
        var rows = [Array(0...second.count)]
        for i in 1...first.count {
            var row = [i]
            for j in 1...second.count {
                var best = min(rows[i - 1][j - 1] + (first[i - 1] == second[j - 1] ? 0 : 1), rows[i - 1][j] + 1, row[j - 1] + 1)
                if i > 1, j > 1, first[i - 1] == second[j - 2], first[i - 2] == second[j - 1] { best = min(best, rows[i - 2][j - 2] + 1) }
                row.append(best)
            }
            rows.append(row)
        }
        return rows[first.count][second.count]
    }

    private static let times: [Set<String>] = [
        ["today"], ["tomorrow", "tmr", "tmrw", "tomorrows"], ["yesterday"], ["morning"], ["afternoon"],
        ["tonight", "tonite", "evening", "night", "nite"],
    ]

    /// A day or a time of day that nobody mentioned: "at nine" doesn't say "9:00 AM".
    private static func namesNewTime(_ written: String, said: String) -> Bool {
        let spoken = TextStats.words(said)
        let (own, words) = (Set(spoken), Set(TextStats.words(written)))
        // Short ones are too close to other words: "eight" is no "night".
        func isKnown(_ time: String) -> Bool { time.count < 6 ? own.contains(time) : wasSaid(time, in: spoken) }
        if times.contains(where: { !$0.isDisjoint(with: words) && !$0.contains(where: isKnown) }) { return true }
        let hour = #"(?i)(?:\d|\b(?:one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|fifteen|thirty|o'?clock)) ?([ap])\.? ?m\b"#
        let known = Set(said.groups(1, of: hour).map { $0.lowercased() })
            .union(own.isDisjoint(with: ["afternoon", "evening", "night", "tonight", "tonite", "noon", "midday"]) ? [] : ["p"])
            .union(own.isDisjoint(with: ["morning", "midnight", "early"]) ? [] : ["a"])
        return written.groups(1, of: #"(?i)\d ?([ap])\.?m\b"#).contains { !known.contains($0.lowercased()) }
    }

    /// Half of a long message is gone.
    private static func isCutShort(_ written: String, said: String) -> Bool {
        // Numbers have a check of their own, and a phone number is ten words or one.
        func count(_ text: String) -> Int { TextStats.contentWords(text).count { !Numbers.spoken.contains($0) && Int($0) == nil } }
        let before = count(said)
        return before >= 8 && count(written) * 2 < before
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

    /// The first place that fits, with its groups.
    fileprivate func pieces(of pattern: String) -> Pieces? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
            let match = regex.firstMatch(in: self, range: NSRange(startIndex..., in: self)), let range = Range(match.range, in: self)
        else { return nil }
        return Pieces(range: range, groups: (0..<match.numberOfRanges).map { Range(match.range(at: $0), in: self).map { String(self[$0]) } ?? "" })
    }
}

private struct Pieces {
    let range: Range<String.Index>
    let groups: [String]
    subscript(_ number: Int) -> String { groups[number] }
}
