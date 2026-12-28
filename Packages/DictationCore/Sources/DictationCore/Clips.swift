import Foundation

/// A text that was copied.
public struct Clip: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID()
    public var text: String
    public var at: Date
    /// Pinned ones stay until the user deletes them.
    public var isPinned = false
}

/// Everything that was copied lately, for pasting it again.
public struct Clips: Codable, Equatable, Sendable {
    /// The newest first.
    private var list: [Clip] = []

    public static let most = 60
    /// Longer texts are left alone: the keyboard has little memory.
    public static let longest = 20_000

    public init() {}

    /// The pinned ones first, and the newest first among each.
    public var shown: [Clip] { list.filter(\.isPinned) + list.filter { !$0.isPinned } }

    /// What was copied last.
    public var newest: Clip? { list.first }

    /// False when there was nothing to keep. A text that is in the list already moves to the front.
    @discardableResult
    public mutating func add(_ text: String, at now: Date) -> Bool {
        guard text.contains(where: { !$0.isWhitespace }), text.utf16.count <= Self.longest else { return false }
        let known = list.firstIndex { $0.text == text }.map { list.remove(at: $0) }
        var clip = known ?? Clip(text: text, at: now)
        clip.at = now
        list.insert(clip, at: 0)
        while list.count(where: { !$0.isPinned }) > Self.most, let last = list.lastIndex(where: { !$0.isPinned }) { list.remove(at: last) }
        return true
    }

    public mutating func pin(_ id: UUID) {
        guard let index = list.firstIndex(where: { $0.id == id }) else { return }
        list[index].isPinned.toggle()
    }

    public mutating func remove(_ id: UUID) { list.removeAll { $0.id == id } }

    /// Deletes all but the pinned ones.
    public mutating func clear() { list.removeAll { !$0.isPinned } }
}
