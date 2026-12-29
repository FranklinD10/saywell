import Foundation

/// Tones and words that came inside a copy of the app, as they came. They go into the user's own
/// lists once, and from then on they are the user's.
public struct Supplied: Codable, Sendable, Equatable {
    public var tones: [OwnTone]
    public var words: [DictionaryEntry]

    public init(tones: [OwnTone] = [], words: [DictionaryEntry] = []) {
        self.tones = tones
        self.words = words
    }

    /// Puts what came with the app into the user's list. True when there was something new. A corrected
    /// one takes the place of the one before, unless the user changed that. One the user deleted stays
    /// away, which is what `taken` is for. One that doesn't fit in any more waits for room. One that a
    /// newer copy no longer brings is taken out, unless the user changed it.
    public static func add<Item: Identifiable & Equatable>(
        _ supplied: [Item], taken: inout [Item], to list: inout [Item], most: Int = .max
    ) -> Bool {
        var isNew = false
        for one in supplied {
            let before = taken.first { $0.id == one.id }
            guard before != one else { continue }
            let index = list.firstIndex { $0.id == one.id }
            if index == nil, before == nil, list.count >= most { continue }
            isNew = true
            taken.removeAll { $0.id == one.id }
            taken.append(one)
            if let index {
                if list[index] == before { list[index] = one }
            } else if before == nil {
                list.append(one)
            }
        }
        // A copy that brings nothing at all says nothing about the ones before.
        if !supplied.isEmpty {
            for old in taken where !supplied.contains(where: { $0.id == old.id }) {
                isNew = true
                taken.removeAll { $0.id == old.id }
                list.removeAll { $0 == old }
            }
        }
        return isNew
    }

    /// The words this list still lacks: those that came with the app and were never taken over.
    public static func waiting(_ supplied: [DictionaryEntry], taken: [DictionaryEntry], in list: [DictionaryEntry]) -> [DictionaryEntry] {
        supplied.filter { one in !(taken + list).contains { $0.id == one.id } }
    }
}
