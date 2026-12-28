/// A number as it was spoken for a blank: "1 7 3", "one seventy three" and "player ID 173" are all 173.
public enum SpokenNumber {
    /// The digits, or nil when something else was said too. `name` is the name of the blank, which
    /// is often said along with the number.
    public static func digits(in heard: String, for name: String) -> String? {
        // An ID is read out digit by digit. Anything else is one number, and never "5-10" or "two to three".
        let isID = words(in: name).contains { ["id", "ids", "uid", "no", "nr", "number", "phone"].contains($0) }
        // A decimal is not put together.
        guard heard.firstMatch(of: /\d\.\d/) == nil, isID || heard.firstMatch(of: /\d\s*[-–]\s*\d/) == nil else { return nil }
        let extra = Set(words(in: name).map(singular) + ["number"])
        let said = words(in: heard).filter { !extra.contains(singular($0)) }
        guard !said.isEmpty else { return nil }
        if let digits = join(said) { return digits }
        guard isID else { return nil }
        // "Two" is often heard as "to". That only counts between single digits.
        let single = said.map { sounds[$0] ?? $0 }
        guard single.allSatisfy({ ($0.count == 1 && isDigits($0)) || (small[$0] ?? 10) < 10 }) else { return nil }
        return join(single)
    }

    private static func join(_ words: [String]) -> String? {
        var result = ""
        // The number that is being put together, the last word of it, and how much the next may add.
        var (number, last, room) = (Int?.none, 0, 0)
        func close() {
            if let number { result += String(number) }
            number = nil
        }
        for word in words {
            if isDigits(word) {
                close()
                result += word
            } else if let value = small[word] ?? tens[word] {
                if let sum = number, value > 0, value < room {
                    number = sum + value
                } else {
                    close()
                    number = value
                }
                last = value
                room = tens[word] == nil ? 0 : 10
            } else if word == "hundred", let sum = number, (1..<100).contains(last) {
                number = sum + last * 99
                (last, room) = (last * 100, 100)
            } else if word == "thousand", let sum = number, (1..<1000).contains(sum) {
                number = sum * 1000
                (last, room) = (0, 1000)
            } else if word != "and" || number == nil {
                return nil
            }
        }
        close()
        return result
    }

    private static func words(in text: String) -> [String] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    private static func singular(_ word: String) -> String { word.count > 2 && word.hasSuffix("s") ? String(word.dropLast()) : word }
    private static func isDigits(_ word: String) -> Bool { word.allSatisfy { ("0"..."9").contains($0) } }

    private static let small: [String: Int] = [
        "zero": 0, "oh": 0, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10,
        "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16, "seventeen": 17, "eighteen": 18,
        "nineteen": 19,
    ]
    private static let tens = [
        "twenty": 20, "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90,
    ]
    private static let sounds = ["to": "2", "too": "2", "for": "4", "won": "1", "ate": "8"]
}
