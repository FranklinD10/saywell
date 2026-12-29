import Foundation

/// A text that was copied.
public struct Clip: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID()
    public var text: String
    public var at: Date
    /// Pinned ones stay until the user deletes them.
    public var isPinned = false
    /// When it was last put in from the list. Copying it again starts anew.
    public var pasted: Date?

    /// The commands in it, when there are several.
    public var commands: [String] {
        let commands = CommandLines.find(in: text)
        return commands.count > 1 ? commands : []
    }
}

/// The commands in a text that somebody else wrote, one to a line. Numbers, points and quotes around
/// them go, because the command would not work with those.
public enum CommandLines {
    public static func find(in text: String) -> [String] {
        text.split(whereSeparator: \.isNewline).compactMap { line in
            var rest = afterMarks(line)
            let number = rest.prefix(while: \.isNumber)
            if !number.isEmpty, let mark = rest.dropFirst(number.count).first, ".):".contains(mark) {
                rest = afterMarks(rest.dropFirst(number.count + 1))
            }
            let command = rest.trimmingCharacters(in: CharacterSet(charactersIn: "`*").union(.whitespaces))
            return Macro.command(command) != nil && command.dropFirst().first?.isLetter == true ? command : nil
        }
    }

    /// The command, when the text is nothing else.
    public static func only(in text: String) -> String? {
        let lines = text.split(whereSeparator: \.isNewline).filter { $0.contains { !$0.isWhitespace } }
        return lines.count == 1 ? find(in: text).first : nil
    }

    private static func afterMarks(_ line: Substring) -> Substring { line.drop { !$0.isLetter && !$0.isNumber && $0 != "/" } }
}

/// Everything that was copied lately, for pasting it again.
public struct Clips: Codable, Equatable, Sendable {
    /// The newest first.
    private var list: [Clip] = []
    private var latest: UUID?

    public static let most = 60
    /// Longer texts are left alone: the keyboard has little memory.
    public static let longest = 20_000

    public init() {}

    /// The pinned ones first, and the newest first among each.
    public var shown: [Clip] { list.filter(\.isPinned) + list.filter { !$0.isPinned } }

    /// What was copied last.
    public var newest: Clip? { list.first }

    /// The one that is on the iPad's clipboard, as far as is known. nil when that was not kept, or
    /// was deleted here.
    public var current: Clip? { list.first { $0.id == latest } }

    /// Something was copied that can't be kept, such as a picture.
    public mutating func loseCurrent() { latest = nil }

    /// False when there was nothing to keep. A text that is in the list already moves to the front. The
    /// commands in a longer text follow it, each on its own.
    @discardableResult
    public mutating func add(_ text: String, at now: Date) -> Bool {
        latest = nil
        guard text.contains(where: { !$0.isWhitespace }), text.utf16.count <= Self.longest else { return false }
        if CommandLines.only(in: text) == nil {
            for command in CommandLines.find(in: text).reversed() { putFirst(command, at: now) }
        }
        latest = putFirst(text, at: now)
        while list.count(where: { !$0.isPinned }) > Self.most, let last = list.lastIndex(where: { !$0.isPinned }) { list.remove(at: last) }
        return true
    }

    @discardableResult
    private mutating func putFirst(_ text: String, at now: Date) -> UUID {
        let known = list.firstIndex { $0.text == text }.map { list.remove(at: $0) }
        var clip = known ?? Clip(text: text, at: now)
        (clip.at, clip.pasted) = (now, nil)
        list.insert(clip, at: 0)
        return clip.id
    }

    public mutating func markPasted(_ id: UUID, at now: Date) {
        guard let index = list.firstIndex(where: { $0.id == id }) else { return }
        list[index].pasted = now
    }

    public mutating func pin(_ id: UUID) {
        guard let index = list.firstIndex(where: { $0.id == id }) else { return }
        list[index].isPinned.toggle()
    }

    public mutating func remove(_ id: UUID) { list.removeAll { $0.id == id } }

    /// Deletes all but the pinned ones.
    public mutating func clear() { list.removeAll { !$0.isPinned } }
}
