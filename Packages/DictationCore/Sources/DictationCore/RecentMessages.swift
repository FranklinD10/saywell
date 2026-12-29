import Foundation

/// The messages somebody wrote last, to use one of them again. They go away by themselves as new ones
/// come in. What should stay is copied, and is then among the copied texts.
public struct RecentMessages: Codable, Equatable, Sendable {
    public struct Message: Codable, Equatable, Identifiable, Sendable {
        public let id: UUID
        public let text: String
        public let at: Date
        /// false for one that was cleared instead.
        public let wasSent: Bool
    }

    public static let most = 20

    /// The newest first.
    public private(set) var messages: [Message] = []

    public init() {}

    /// The same message again moves to the top. "Ok" and other single words would only push out the
    /// ones worth using again, but a command can be one word.
    public mutating func add(_ text: String, wasSent: Bool, at now: Date) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count <= Clips.longest, text.hasPrefix("/") || TextStats.words(text).count > 1 else { return }
        let before = messages.first { $0.text == text }
        messages.removeAll { $0.text == text }
        messages.insert(Message(id: before?.id ?? UUID(), text: text, at: now, wasSent: wasSent || before?.wasSent == true), at: 0)
        messages = Array(messages.prefix(Self.most))
    }

    public mutating func remove(_ id: UUID) { messages.removeAll { $0.id == id } }

    public mutating func clear() { messages = [] }
}
