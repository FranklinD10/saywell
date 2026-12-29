import Foundation

/// What the user made and taught the app, in one file to keep in a safe place. No recordings, no
/// copied texts and no keys.
public struct Backup: Codable, Equatable, Sendable {
    public var madeAt: Date
    public var macros: [Macro]
    public var tones: [OwnTone]
    public var words: [DictionaryEntry]
    public var voice: VoiceMemory
    /// The messages the app learned from. Backups from before 0.8 don't have them.
    public var messages: MessageMemory?
    public var switches: [String: Bool]
    public var engine: String?
    /// The ones that came inside that copy of the app and were never changed. A newer copy may bring
    /// them corrected, or leave them out on purpose.
    public var came: Set<UUID>

    public init(
        madeAt: Date, macros: [Macro] = [], tones: [OwnTone] = [], words: [DictionaryEntry] = [], voice: VoiceMemory = VoiceMemory(),
        messages: MessageMemory? = nil, switches: [String: Bool] = [:], engine: String? = nil, came: Set<UUID> = []
    ) {
        self.madeAt = madeAt
        self.macros = macros
        self.tones = tones
        self.words = words
        self.voice = voice
        self.messages = messages
        self.switches = switches
        self.engine = engine
        self.came = came
    }

    /// nil when the file is something else.
    public init?(file: Data) {
        guard let backup = try? JSONDecoder().decode(Backup.self, from: file) else { return nil }
        self = backup
    }

    public func file() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }

    /// Puts what was saved back into a list, and says how many that were. The saved one takes the place
    /// of the one with the same id. Nothing is taken out. What had come with the app is left to the app
    /// when this copy `brings` its own.
    public func putBack<Item: Identifiable & Equatable>(
        _ saved: [Item], brings: Bool, into list: inout [Item], most: Int = .max
    ) -> Int where Item.ID == UUID {
        var count = 0
        for one in saved {
            let isUntouched = came.contains(one.id)
            if isUntouched, brings { continue }
            if let index = list.firstIndex(where: { $0.id == one.id }) {
                guard list[index] != one, !isUntouched else { continue }
                list[index] = one
            } else {
                guard list.count < most else { continue }
                list.append(one)
            }
            count += 1
        }
        return count
    }
}
