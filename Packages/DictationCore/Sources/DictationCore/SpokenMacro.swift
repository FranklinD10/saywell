import Foundation

/// A macro asked for by voice: "macro mute, player 12, 30 minutes". It goes into the keyboard's box with
/// the blanks filled in that were said, and out only with a tap.
public struct SpokenMacro: Equatable, Sendable {
    public let macro: Macro
    /// What was said for its blanks, by their names. The others stay open.
    public let answers: [String: String]

    /// nil when no macro was asked for: "Marco is here" and "the macro is broken" are messages.
    public static func find(in heard: String, macros: @autoclosure () -> [Macro]) -> SpokenMacro? {
        var words = heard.replacing(/(\d),(\d{3})\b/) { "\($0.1)\($0.2)" }
            .split { !($0.isLetter || $0.isNumber || $0 == "'" || $0 == "\u{2019}") }.map { $0.lowercased() }
        let polite: Set<String> = ["saywell", "please", "use", "open", "the", "my"]
        while let first = words.first, TextStats.fillers.contains(first) || polite.contains(first) { words.removeFirst() }
        // "Macro" is often heard as one of the others.
        guard words.count > 1, ["macro", "macros", "micro", "marco"].contains(words[0]) else { return nil }
        words.removeFirst()
        if words.count > 1, ["for", "called", "named"].contains(words[0]) { words.removeFirst() }
        guard let (macro, count) = named(words, in: macros()) else { return nil }
        return SpokenMacro(macro: macro, answers: answers(in: Array(words[count...]), for: macro))
    }

    // MARK: Which one

    /// The macro whose name comes first, and how many words that name took.
    private static func named(_ words: [String], in macros: [Macro]) -> (Macro, Int)? {
        func tight(_ text: String) -> String { text.lowercased().filter { $0.isLetter || $0.isNumber } }
        var best: (macro: Macro, count: Int, score: Double)?
        for count in 1...min(7, words.count) {
            let said = words[..<count].joined(separator: " ")
            let letters = tight(said)
            var isStart: [Macro] = []
            for macro in macros {
                let name = tight(macro.name)
                var score = 0.0
                if name == letters {
                    score = 2
                } else if letters.count >= 4 {
                    if name.hasPrefix(letters) { isStart.append(macro) }
                    if abs(macro.name.split(separator: " ").count - count) <= 1 { score = SoundAlike.score(said, macro.name) }
                }
                if score >= 0.85, score > best?.score ?? 0 || (score == best?.score && count > best?.count ?? 0) { best = (macro, count, score) }
            }
            // "Mute" is enough for "Mute player", unless there is another one that starts like that.
            if isStart.count == 1, best?.score ?? 0 < 0.9 { best = (isStart[0], count, 0.9) }
        }
        return best.map { ($0.macro, $0.count) }
    }

    // MARK: What goes in its blanks

    private struct Number {
        var words: [String]
        /// The words between the number before and this one.
        let before: [String]
        var after: String?
    }

    private static func answers(in said: [String], for macro: Macro) -> [String: String] {
        var box = BoxText()
        box.put(macro)
        var open: [BoxText.Blank] = []
        for blank in box.blanks where !open.contains(where: { $0.name == blank.name }) { open.append(blank) }
        var rest = said
        var answers: [String: String] = [:]
        // The answers a blank offers, the longest first: "sexual harassment" before "harassment".
        for blank in open where !blank.wantsNumber {
            for offer in blank.answers.sorted(by: { $0.count > $1.count }) {
                let words = offer.lowercased().split { !($0.isLetter || $0.isNumber) }.map(String.init)
                guard !words.isEmpty, let start = place(of: words, in: rest) else { continue }
                answers[blank.name] = offer
                rest.removeSubrange(start..<start + words.count)
                break
            }
        }
        var numbers = numbers(in: rest)
        func fill(_ blank: BoxText.Blank, with number: Number) -> Bool {
            guard let digits = SpokenNumber.digits(in: number.words.joined(separator: " "), for: blank.name) else { return false }
            answers[blank.name] = digits
            return true
        }
        func isOpen(_ blank: BoxText.Blank) -> Bool { blank.wantsNumber && answers[blank.name] == nil }
        // "Player 12" and "30 minutes" say which blank they are for.
        numbers.removeAll { number in
            open.contains { blank in
                let labels = labels(of: blank)
                let isMeant = number.before.contains(where: labels.contains) || number.after.map { units.contains($0) && labels.contains($0) } == true
                return isOpen(blank) && isMeant && fill(blank, with: number)
            }
        }
        // The rest goes in as it was said.
        for number in numbers { if let blank = open.first(where: isOpen) { _ = fill(blank, with: number) } }
        return answers
    }

    private static func place(of words: [String], in text: [String]) -> Int? {
        guard text.count >= words.count else { return nil }
        return (0...text.count - words.count).first { start in
            zip(text[start...], words).allSatisfy { singular($0) == singular($1) }
        }
    }

    /// What people call it: "player" for "player ID".
    private static func labels(of blank: BoxText.Blank) -> Set<String> {
        let words = Set(blank.name.lowercased().split { !$0.isLetter }.map { singular(String($0)) })
        return words.subtracting(["id", "uid", "number", "no", "nr", "the", "of"]).union(words.contains("minute") ? ["min"] : [])
    }

    private static func numbers(in words: [String]) -> [Number] {
        func isDigits(_ word: String) -> Bool { word.allSatisfy(\.isNumber) }
        func isNumber(_ word: String) -> Bool { isDigits(word) || TextStats.numberWords[word] != nil || tens.contains(word) }
        var found: [Number] = []
        var before: [String] = []
        var isRunning = false
        for word in words {
            if isNumber(word) {
                // Digits read out one by one are one number. "173 15" are two.
                if isRunning, let last = found.last?.words.last, !(isDigits(word) && word.count > 1), !(isDigits(last) && last.count > 1) {
                    found[found.count - 1].words.append(word)
                } else {
                    found.append(Number(words: [word], before: before.map(singular)))
                }
                before = []
                isRunning = true
            } else {
                if isRunning { found[found.count - 1].after = singular(word) }
                // "30 minutes" is settled, so "minutes" doesn't belong to the next number.
                before.append(word)
                isRunning = false
            }
        }
        return found
    }

    /// What stands behind its number: "30 minutes", but "player 12".
    private static let units: Set<String> = ["minute", "min", "hour", "day", "week", "month", "second"]
    private static let tens: Set<String> = ["twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety", "hundred", "thousand"]
    private static func singular(_ word: String) -> String { word.count > 3 && word.hasSuffix("s") ? String(word.dropLast()) : word }
}
