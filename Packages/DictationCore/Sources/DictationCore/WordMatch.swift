import Foundation

/// A line somebody read out, set against what came out as text. Capitals, punctuation, "10" for
/// "ten" and "I am" for "I'm" make no difference.
public struct WordMatch: Sendable, Equatable {
    public struct Change: Sendable, Equatable, Hashable {
        public var meant: String
        public var heard: String

        public init(meant: String, heard: String) {
            self.meant = meant
            self.heard = heard
        }
    }

    public struct Mark: Sendable, Equatable {
        public var word: String
        public var isRight: Bool
    }

    /// Words of the line that were missed, added or taken for another word.
    public private(set) var mistakes = 0
    /// Words in the line.
    public private(set) var words = 0
    /// Each word or few words that came out as something else, in order.
    public private(set) var changes: [Change] = []
    /// The words of the line, and whether each one came out.
    public private(set) var marks: [Mark] = []
    /// Words of the text that match the line.
    public private(set) var right: [String] = []

    /// 1 when every word came out.
    public var share: Double { words == 0 ? 0 : max(0, 1 - Double(mistakes) / Double(words)) }

    /// `isInside`: the heard text may have more before and after it that isn't part of the line.
    public init(meant: String, heard: String, isInside: Bool = false) {
        let line = Self.tokens(meant), text = Self.tokens(heard)
        words = line.units.count
        let steps = Self.align(line.units.map(\.key), text.units.map(\.key), isInside: isInside)

        var wrong: Set<Int> = []
        // The words of one run of mistakes, which are judged together.
        var ours: [Int] = [], theirs: [Int] = []
        func close() {
            defer { (ours, theirs) = ([], []) }
            guard !ours.isEmpty, !theirs.isEmpty else { return }
            let meant = ours.map { line.words[$0] }, heard = theirs.map { text.words[$0] }
            if meant.count == heard.count, zip(meant, heard).allSatisfy({ SoundAlike.score($0, $1) >= 0.35 }) {
                changes += zip(meant, heard).map { Change(meant: $0, heard: $1) }
            } else if meant.count <= 3, heard.count <= 3 {
                changes.append(Change(meant: meant.joined(separator: " "), heard: heard.joined(separator: " ")))
            }
        }
        for step in steps {
            let our = step.ours.map { line.units[$0].word }, their = step.theirs.map { text.units[$0].word }
            switch step.kind {
            case .same:
                close()
                right += Self.once(their).map { text.words[$0] }
            case .joined:
                // The right words, written apart or together: "side load".
                close()
                let written = Change(
                    meant: Self.once(our).map { line.words[$0] }.joined(separator: " "),
                    heard: Self.once(their).map { text.words[$0] }.joined(separator: " "))
                changes.append(written)
            case .other:
                mistakes += max(our.count, their.count)
                wrong.formUnion(our)
                for word in our where ours.last != word { ours.append(word) }
                for word in their where theirs.last != word { theirs.append(word) }
            }
        }
        close()
        marks = line.words.enumerated().map { Mark(word: $1, isRight: !wrong.contains($0)) }
    }

    private static func once(_ indexes: [Int]) -> [Int] {
        indexes.reduce(into: []) { if $0.last != $1 { $0.append($1) } }
    }

    // MARK: Words

    /// One comparable piece of a word: "I'm" has two, and "twenty five" is one.
    private struct Unit {
        let key: String
        let word: Int
    }

    private static let spoken: [String: [String]] = [
        "gonna": ["going", "to"], "wanna": ["want", "to"], "gotta": ["got", "to"], "okay": ["ok"], "alright": ["all", "right"],
        "o'clock": ["oclock"], "mister": ["mr"], "cause": ["because"], "1st": ["first"], "2nd": ["second"], "3rd": ["third"],
        "that's": ["that", "is"], "it's": ["it", "is"], "he's": ["he", "is"], "she's": ["she", "is"], "there's": ["there", "is"],
        "here's": ["here", "is"], "what's": ["what", "is"], "where's": ["where", "is"], "who's": ["who", "is"], "let's": ["let", "us"],
    ]
    private static let tens = [
        "twenty": 20, "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90,
    ]

    /// The number that starts at `index`, written out or in digits, and how many words it takes:
    /// "two hundred and fifty" is 250, and four words.
    private static func number(in words: [String], at index: Int) -> (value: Int, count: Int)? {
        func small(_ at: Int) -> (value: Int, count: Int)? {
            guard words.indices.contains(at) else { return nil }
            if let ten = tens[words[at]] {
                if words.indices.contains(at + 1), let one = TextStats.numberWords[words[at + 1]].flatMap(Int.init), (1...9).contains(one) {
                    return (ten + one, 2)
                }
                return (ten, 1)
            }
            return TextStats.numberWords[words[at]].flatMap(Int.init).map { ($0, 1) }
        }
        guard var (value, count) = small(index) else { return nil }
        for (name, size) in [("hundred", 100), ("thousand", 1000)] where words.indices.contains(index + count) && words[index + count] == name {
            value *= size
            count += 1
            let and = words.indices.contains(index + count) && words[index + count] == "and" ? 1 : 0
            if let rest = small(index + count + and), rest.value < size {
                value += rest.value
                count += and + rest.count
            }
        }
        return (value, count)
    }

    private static func tokens(_ text: String) -> (words: [String], units: [Unit]) {
        let written = text
            .replacingOccurrences(of: "\u{2019}", with: "'")
            .replacingOccurrences(of: #"[$£€](\d+)"#, with: "$1 dollars", options: .regularExpression)
            .replacingOccurrences(of: #"(\d)\s?%"#, with: "$1 percent", options: .regularExpression)
            .replacingOccurrences(of: #"(\d)(am|pm)\b"#, with: "$1 $2", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: #"\b([ap])\.\s?m\b\.?"#, with: "$1m", options: [.regularExpression, .caseInsensitive])
        func isPart(_ character: Character) -> Bool { character.isLetter || character.isNumber || character == "'" }
        // A word is kept as it is written, "Wi-Fi" and "3:30" too, and compared piece by piece.
        let words = written.split(whereSeparator: \.isWhitespace).compactMap { part -> String? in
            guard let first = part.firstIndex(where: { $0.isLetter || $0.isNumber }), let last = part.lastIndex(where: { $0.isLetter || $0.isNumber })
            else { return nil }
            return String(part[first...last])
        }
        let small = words.map { $0.lowercased() }
        var units: [Unit] = []
        var index = 0
        while index < words.count {
            if let number = number(in: small, at: index) {
                units.append(Unit(key: String(number.value), word: index))
                index += number.count
                continue
            }
            for piece in small[index].split(whereSeparator: { !isPart($0) }).map(String.init) {
                units += (spoken[piece] ?? TextStats.normalise(piece)).map { Unit(key: $0, word: index) }
            }
            index += 1
        }
        return (words, units.filter { !$0.key.isEmpty })
    }

    // MARK: Lining up

    private struct Step {
        enum Kind { case same, joined, other }
        let kind: Kind
        let ours: Range<Int>
        let theirs: Range<Int>
    }

    private static let digits = Dictionary(TextStats.numberWords.map { ($1, $0) }, uniquingKeysWith: { first, _ in first })

    /// Whether words run together make another one: "5 City" is "FiveCity", and "4 7 2" is "472".
    private static func joins(_ words: ArraySlice<String>, _ whole: String) -> Bool {
        words.joined() == whole || words.map { digits[$0] ?? $0 }.joined() == whole
    }

    /// The cheapest way to turn one list of words into the other.
    private static func align(_ a: [String], _ b: [String], isInside: Bool) -> [Step] {
        var cost = [[Double]](repeating: [Double](repeating: 0, count: b.count + 1), count: a.count + 1)
        var from = [[(Int, Int, Step.Kind)]](
            repeating: [(Int, Int, Step.Kind)](repeating: (0, 0, .same), count: b.count + 1), count: a.count + 1)
        var known: [String: [Character]] = [:]
        func sounds(_ word: String) -> [Character] {
            if let known = known[word] { return known }
            let new = SoundAlike.sounds(word)
            known[word] = new
            return new
        }
        let (ours, theirs) = (a.map(sounds), b.map(sounds))
        for i in 0...a.count {
            for j in 0...b.count where i > 0 || j > 0 {
                var best = Double.infinity
                func offer(_ value: Double, _ back: (Int, Int, Step.Kind)) {
                    if value < best { (best, from[i][j]) = (value, back) }
                }
                if i > 0, j > 0 {
                    if a[i - 1] == b[j - 1] {
                        offer(cost[i - 1][j - 1], (1, 1, .same))
                    } else {
                        // Of two equal ways, the one that pairs words that sound alike.
                        offer(cost[i - 1][j - 1] + 1 - 0.01 * SoundAlike.score(ours[i - 1], theirs[j - 1]), (1, 1, .other))
                    }
                    for size in 2...3 {
                        if j >= size, joins(b[(j - size)..<j], a[i - 1]) { offer(cost[i - 1][j - size], (1, size, .joined)) }
                        if i >= size, joins(a[(i - size)..<i], b[j - 1]) { offer(cost[i - size][j - 1], (size, 1, .joined)) }
                    }
                }
                if i > 0 { offer(cost[i - 1][j] + 1, (1, 0, .other)) }
                if j > 0 { offer(cost[i][j - 1] + (isInside && (i == 0 || i == a.count) ? 0.001 : 1), (0, 1, .other)) }
                cost[i][j] = best
            }
        }
        var steps: [Step] = []
        var (i, j) = (a.count, b.count)
        while i > 0 || j > 0 {
            let (di, dj, kind) = from[i][j]
            // Text before and after the line isn't part of it.
            if !(isInside && di == 0 && (i == 0 || i == a.count)) {
                steps.append(Step(kind: kind, ours: (i - di)..<i, theirs: (j - dj)..<j))
            }
            (i, j) = (i - di, j - dj)
        }
        return steps.reversed()
    }
}
