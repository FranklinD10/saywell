import Foundation

/// How alike two words sound in English, whatever their spelling: 1 for "heart" and "hurt", about
/// 0.9 for "former" and "formal", 0.1 for "yes" and "no". It tells a word that was misheard from
/// one the speaker changed their mind about.
public enum SoundAlike {
    public static func score(_ a: String, _ b: String) -> Double { score(sounds(a), sounds(b)) }

    static func score(_ x: [Character], _ y: [Character]) -> Double {
        guard !x.isEmpty, !y.isEmpty else { return 0 }
        var above = [0.0]
        for (j, sound) in y.enumerated() { above.append(above[j] + leftOut(sound, isLast: j == y.count - 1)) }
        for (i, first) in x.enumerated() {
            var row = [above[0] + leftOut(first, isLast: i == x.count - 1)]
            for (j, second) in y.enumerated() {
                row.append(min(
                    above[j] + swapped(first, second), above[j + 1] + leftOut(first, isLast: i == x.count - 1),
                    row[j] + leftOut(second, isLast: j == y.count - 1)))
            }
            above = row
        }
        return max(0, 1 - above[y.count] / max(weight(x), weight(y)))
    }

    /// Letters turned into rough sounds: S is "sh", C is "ch", T is "th", J is the end of "bridge",
    /// and every run of vowels is one "a", because accents change vowels the most.
    static func sounds(_ text: String) -> [Character] {
        let plain = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US"))
        let words = plain.split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }
        return words.flatMap { word -> [Character] in
            var sound = names[String(word)] ?? String(word)
            for (pattern, code) in spellings {
                sound = sound.replacingOccurrences(of: pattern, with: code, options: .regularExpression)
            }
            return Array(sound)
        }
    }

    private static let names = [
        "0": "zero", "1": "one", "2": "two", "3": "three", "4": "four", "5": "five", "6": "six", "7": "seven",
        "8": "eight", "9": "nine", "10": "ten",
    ]
    private static let spellings: [(String, String)] = [
        ("^kn", "n"), ("^wr", "r"), ("^who", "ho"), ("^wh", "w"), ("^two", "to"), ("^gh", "g"), ("tch", "C"), ("ch", "C"), ("sh", "S"),
        ("ph", "f"), ("th", "T"), ("ck", "k"), ("dge", "J"), ("igh", "i"), ("gh", ""), ("qu", "kw"), ("x", "ks"),
        ("tion", "Sn"), ("ng", "n"), ("c(?=[eiy])", "s"), ("c", "k"), ("(?<=[^aeiou])e$", ""), (#"(.)\1"#, "$1"),
        ("[aeiouy]+", "a"),
    ]

    private static let families: [Set<Character>] = [
        ["t", "d", "T"], ["s", "z", "S", "C", "J"], ["p", "b"], ["f", "v"], ["k", "g"], ["m", "n"], ["l", "r"],
    ]

    private static func swapped(_ a: Character, _ b: Character) -> Double {
        if a == b { return 0 }
        if a == "a" || b == "a" { return 1 }
        if families.contains(where: { $0.contains(a) && $0.contains(b) }) { return 0.35 }
        let lips: Set<Character> = ["b", "v", "f", "p", "w"]
        let hiss: Set<Character> = ["T", "s", "z", "f"]
        return lips.isSuperset(of: [a, b]) || hiss.isSuperset(of: [a, b]) ? 0.5 : 1
    }

    /// Vowels, r, l, h and the last sound of a word are the ones that go missing.
    private static func leftOut(_ sound: Character, isLast: Bool) -> Double {
        switch sound {
        case "a": 0.25
        case "r", "l", "h": 0.4
        default: isLast ? 0.5 : 0.8
        }
    }

    private static func weight(_ sounds: [Character]) -> Double {
        sounds.reduce(0) { $0 + ($1 == "a" ? 0.35 : 1) }
    }

    // MARK: One word against thousands

    /// The sounds of a word, ready to be compared quickly.
    struct Code: Sendable {
        let sounds: [UInt8]
        let weight: Double

        init(_ text: String) {
            let found = SoundAlike.sounds(text)
            sounds = found.map { min($0.asciiValue ?? 0, 127) }
            weight = SoundAlike.weight(found)
        }
    }

    private struct Costs: Sendable {
        var swapped = [Double](repeating: 1, count: 128 * 128)
        var inside = [Double](repeating: 0.8, count: 128)
        var last = [Double](repeating: 0.5, count: 128)
    }

    private static let costs: Costs = {
        var costs = Costs()
        let sounds = (UInt8(48)..<123).map { (Int($0), Character(UnicodeScalar($0))) }.filter { $0.1.isLetter || $0.1.isNumber }
        for (a, first) in sounds {
            costs.inside[a] = leftOut(first, isLast: false)
            costs.last[a] = leftOut(first, isLast: true)
            for (b, second) in sounds { costs.swapped[a * 128 + b] = swapped(first, second) }
        }
        return costs
    }()

    /// The same as `score`, or 0 as soon as it is clear that it stays below `least`.
    static func score(_ x: Code, _ y: Code, atLeast least: Double) -> Double {
        guard !x.sounds.isEmpty, !y.sounds.isEmpty else { return 0 }
        let (heaviest, costs) = (max(x.weight, y.weight), costs)
        let most = (1 - least) * heaviest + 1e-9
        func lost(_ sound: UInt8, _ isLast: Bool) -> Double { isLast ? costs.last[Int(sound)] : costs.inside[Int(sound)] }
        let width = y.sounds.count
        var above = [Double](repeating: 0, count: width + 1)
        for j in 0..<width { above[j + 1] = above[j] + lost(y.sounds[j], j == width - 1) }
        var row = above
        for (i, first) in x.sounds.enumerated() {
            let gone = lost(first, i == x.sounds.count - 1)
            row[0] = above[0] + gone
            var least = row[0]
            for j in 0..<width {
                let second = y.sounds[j]
                let change = above[j] + costs.swapped[Int(first) * 128 + Int(second)]
                row[j + 1] = min(change, min(above[j + 1] + gone, row[j] + lost(second, j == width - 1)))
                least = min(least, row[j + 1])
            }
            if least > most { return 0 }
            swap(&above, &row)
        }
        let score = 1 - above[width] / heaviest
        return score >= least - 1e-9 ? score : 0
    }
}
