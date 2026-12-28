import DictationCore
import Foundation

/// The user's macros, with the ones that came inside this copy of the app.
enum MacroShelf {
    static func read() -> MacroList {
        var list = DictateLink.place.readMacros()
        if list.take(supplied) { try? DictateLink.place.writeMacros(list) }
        return list
    }

    private static let supplied: [Macro] = OwnFile.read("OwnMacros")
}

/// The user's own tones, with the ones that came inside this copy of the app.
enum ToneShelf {
    static func read() -> [OwnTone] {
        let place = DictateLink.place
        var (tones, taken) = (place.readTones(), place.readTaken())
        if Supplied.add(supplied, taken: &taken.tones, to: &tones, most: OwnTone.most) {
            try? place.writeTones(tones)
            try? place.writeTaken(taken)
        }
        return tones
    }

    private static let supplied: [OwnTone] = OwnFile.read("OwnTones")
}

/// The words that came inside this copy of the app. The app takes them into its dictionary.
enum WordShelf {
    /// True when there was something new.
    static func add(to entries: inout [DictionaryEntry]) -> Bool {
        var taken = DictateLink.place.readTaken()
        guard Supplied.add(supplied, taken: &taken.words, to: &entries) else { return false }
        try? DictateLink.place.writeTaken(taken)
        return true
    }

    /// What the keyboard corrects with: the app's dictionary, and what the app hasn't taken yet.
    static func forTheKeyboard() -> PersonalDictionary {
        let entries = DictateLink.link?.readDictionary()?.entries ?? []
        return PersonalDictionary(entries: entries + Supplied.waiting(supplied, taken: DictateLink.place.readTaken().words, in: entries))
    }

    private static let supplied: [DictionaryEntry] = OwnFile.read("OwnWords")
}

/// Files that can be put into the app before it is installed. The public code comes without them.
private enum OwnFile {
    static func read<Item: Decodable>(_ name: String) -> [Item] {
        guard let url = Bundle.main.url(forResource: name, withExtension: "json"), let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([Item].self, from: data)) ?? []
    }
}
