import Foundation

/// The message while it is written inside the keyboard: its words, where the cursor is or what is
/// selected, and the blanks a macro brought along. It knows nothing of the screen.
public struct BoxText: Codable, Equatable, Sendable {
    public private(set) var before = ""
    public private(set) var selected = ""
    public private(set) var after = ""
    /// The blanks that came with a macro, by name, each with the answers it offers. In the text a
    /// blank is its name in braces.
    private var answers: [String: [String]] = [:]
    /// The blank being filled in, with what stood around it.
    private var filling: Filling?
    private var given: [Answer] = []

    private struct Filling: Codable, Equatable, Sendable {
        var name: String
        var prefix: String
        var suffix: String
    }

    /// What somebody filled in.
    public struct Answer: Codable, Equatable, Sendable {
        public let name: String
        public let text: String
    }

    /// A blank that is still open.
    public struct Blank: Equatable, Sendable {
        public let name: String
        /// Where it stands, counted the way UIKit counts text.
        public let range: Range<Int>
        public let answers: [String]
        /// Whether the number keys suit it best.
        public var wantsNumber: Bool {
            let words = name.lowercased().split { !$0.isLetter && $0 != "#" }
            return words.contains { Blank.numbers.contains(String($0)) }
        }

        private static let numbers: Set<String> = [
            "id", "ids", "uid", "number", "numbers", "no", "nr", "#", "minutes", "minute", "min", "mins", "hours", "hour", "days", "day",
            "amount", "duration", "level", "price", "money", "count", "age", "phone",
        ]
    }

    public init() {}
    public init(_ text: String) { before = text }

    public var text: String { before + selected + after }
    public var isEmpty: Bool { before.isEmpty && selected.isEmpty && after.isEmpty }
    /// A command such as "/help". Its words and capitals have to stay exactly as they are.
    public var isCommand: Bool { text.first { !$0.isWhitespace } == "/" }
    /// The cursor, or what is selected, counted the way UIKit counts text.
    public var selection: Range<Int> {
        let start = before.utf16.count
        return start..<(start + selected.utf16.count)
    }

    // MARK: Writing

    public mutating func insert(_ new: String) {
        before += new
        selected = ""
    }

    /// Types words that were said, apart from the words around them. Returns what stands before the
    /// cursor of it.
    public mutating func insertWords(_ new: String) -> String {
        // What stands around a blank is meant to be there.
        if selectedBlank != nil {
            insert(new)
            return new
        }
        var text = new
        if let last = before.last, !last.isWhitespace, !"([{“‘/@#".contains(last), !isCommand || last.isLetter || last.isNumber {
            text = " " + text
        }
        insert(text)
        if let next = after.first, next.isLetter || next.isNumber, text.last?.isWhitespace == false { after = " " + after }
        return text
    }

    /// Takes out what goes into the app now. Commands on several lines go one at a time where a line
    /// break would send: together they would be one long, wrong command.
    public mutating func takeMessage(byLine: Bool) -> String {
        let all = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let lines = all.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard byLine, isCommand, lines.count > 1 else {
            self = BoxText()
            return all
        }
        showFirst(of: Array(lines.dropFirst()))
        return lines[0]
    }

    /// How many commands wait, one to a line.
    public var waiting: Int { isCommand ? text.split(whereSeparator: \.isNewline).count : 0 }

    /// Puts commands below the ones that wait already. Any other text makes way for them.
    public mutating func lineUp(_ commands: [String]) {
        let before = isCommand ? text.split(whereSeparator: \.isNewline).map(String.init) : []
        showFirst(of: before + commands)
    }

    /// The cursor stands in the command that goes next, so that this one can be seen.
    private mutating func showFirst(of lines: [String]) {
        self = BoxText(lines.first ?? "")
        if lines.count > 1 { after = "\n" + lines.dropFirst().joined(separator: "\n") }
    }

    /// Deletes what is selected, or else what stands before the cursor. A blank goes as a whole.
    public mutating func deleteBackward() {
        guard selected.isEmpty else {
            selected = ""
            return
        }
        before.removeLast(min(before.count, blankBefore.map { $0.name.count + 2 } ?? 1))
    }

    public mutating func replaceAll(with new: String) {
        (before, selected, after) = (new, "", "")
        filling = nil
    }

    // MARK: The cursor

    /// Moves the cursor by whole characters. It stops at a blank by selecting it.
    public mutating func move(by offset: Int) {
        for _ in 0..<abs(offset) {
            if offset < 0 { stepBack() } else { stepForward() }
        }
        startFilling()
    }

    private mutating func stepBack() {
        if !selected.isEmpty {
            after = selected + after
            selected = ""
        } else if let blank = blankBefore {
            let length = blank.name.count + 2
            selected = String(before.suffix(length))
            before.removeLast(length)
        } else if !before.isEmpty {
            after = String(before.removeLast()) + after
        }
    }

    private mutating func stepForward() {
        if !selected.isEmpty {
            before += selected
            selected = ""
        } else if after.first == "{", let blank = blanks.first(where: { $0.range.lowerBound == before.utf16.count }) {
            let length = blank.name.count + 2
            selected = String(after.prefix(length))
            after.removeFirst(length)
        } else if !after.isEmpty {
            before.append(after.removeFirst())
        }
    }

    /// Selects what is between two places, or puts the cursor there when they are the same. Never
    /// splits a character or a blank.
    public mutating func select(_ first: Int, _ second: Int) {
        var (low, high) = (min(first, second), max(first, second))
        for blank in blanks where blank.range.lowerBound < high && blank.range.upperBound > low {
            low = min(low, blank.range.lowerBound)
            high = max(high, blank.range.upperBound)
        }
        let text = text
        cut(text, from: Self.index(low, in: text), to: Self.index(high, in: text))
        startFilling()
    }

    public mutating func selectWord(at offset: Int) {
        if let blank = blanks.first(where: { $0.range.contains(offset) }) {
            select(blank.range.lowerBound, blank.range.upperBound)
            return
        }
        let text = text
        func isPart(_ character: Character) -> Bool { character.isLetter || character.isNumber || "'’-_".contains(character) }
        var start = Self.index(offset, in: text)
        var end = start
        while end < text.endIndex, isPart(text[end]) { end = text.index(after: end) }
        while start > text.startIndex, isPart(text[text.index(before: start)]) { start = text.index(before: start) }
        if start == end, end < text.endIndex { end = text.index(after: end) }
        cut(text, from: start, to: end)
        startFilling()
    }

    public mutating func selectAll() {
        (before, selected, after) = ("", text, "")
    }

    private mutating func cut(_ text: String, from start: String.Index, to end: String.Index) {
        (before, selected, after) = (String(text[..<start]), String(text[start..<max(start, end)]), String(text[max(start, end)...]))
    }

    /// The first whole character at or after a place counted the way UIKit does.
    private static func index(_ offset: Int, in text: String) -> String.Index {
        var at = 0
        for index in text.indices {
            if at >= offset { return index }
            at += text[index].utf16.count
        }
        return text.endIndex
    }

    // MARK: Blanks

    /// The blanks that are still open, in the order they stand.
    public var blanks: [Blank] {
        guard !answers.isEmpty else { return [] }
        let text = text
        var found: [Blank] = []
        var rest = text[...]
        while let start = rest.firstIndex(of: "{") {
            rest = text[text.index(after: start)...]
            guard let end = rest.firstIndex(where: { $0 == "{" || $0 == "}" }), text[end] == "}" else { continue }
            let name = String(rest[..<end])
            guard let known = answers[name] else { continue }
            found.append(Blank(name: name, range: start.utf16Offset(in: text)..<(end.utf16Offset(in: text) + 1), answers: known))
            rest = text[text.index(after: end)...]
        }
        return found
    }

    /// The blank that is selected, and is replaced by the next thing typed or said.
    public var selectedBlank: Blank? {
        guard selected.first == "{" else { return nil }
        let selection = selection
        return blanks.first { $0.range == selection }
    }

    private var blankBefore: Blank? {
        guard before.last == "}" else { return nil }
        let end = before.utf16.count
        return blanks.last { $0.range.upperBound == end }
    }

    /// Puts a macro in at the cursor and selects its first blank. A command only works alone, so
    /// it takes the place of what was there.
    public mutating func put(_ macro: Macro) {
        let (words, known) = macro.parts
        if BoxText(words).isCommand {
            self = BoxText()
        } else if let last = before.last, !last.isWhitespace {
            before += " "
        }
        answers.merge(known) { mine, new in new.isEmpty ? mine : new }
        let start = before.utf16.count
        insert(words)
        if let first = blanks.first(where: { $0.range.lowerBound >= start }) { select(first.range.lowerBound, first.range.upperBound) }
    }

    /// Goes to the next blank, and from the last one back to the first. False when none is open.
    @discardableResult
    public mutating func goToNextBlank() -> Bool {
        settle()
        let (all, from) = (blanks, selection.upperBound)
        guard let next = all.first(where: { $0.range.lowerBound >= from }) ?? all.first else { return false }
        select(next.range.lowerBound, next.range.upperBound)
        return true
    }

    /// Fills in the selected blank and goes on to the next one, or to the end.
    public mutating func answer(_ text: String) {
        insert(text)
        if !goToNextBlank() { move(by: after.count) }
    }

    /// Ends filling in a blank. Others of the same name get the same answer.
    public mutating func settle() {
        guard let done = finish() else { return }
        let blank = "{\(done.name)}"
        before = before.replacingOccurrences(of: blank, with: done.text)
        after = after.replacingOccurrences(of: blank, with: done.text)
    }

    /// What was filled in since this was asked last, to offer it again another time.
    public mutating func takeAnswers() -> [Answer] {
        defer { given = [] }
        return given
    }

    private mutating func startFilling() {
        guard let blank = selectedBlank else { return }
        _ = finish()
        filling = Filling(name: blank.name, prefix: before, suffix: after)
    }

    private mutating func finish() -> Answer? {
        guard let filling else { return nil }
        self.filling = nil
        let text = text
        guard text.hasPrefix(filling.prefix), text.hasSuffix(filling.suffix), text.count > filling.prefix.count + filling.suffix.count
        else { return nil }
        let value = text.dropFirst(filling.prefix.count).dropLast(filling.suffix.count).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, !value.contains("{\(filling.name)}") else { return nil }
        let answer = Answer(name: filling.name, text: value)
        given.append(answer)
        return answer
    }
}
