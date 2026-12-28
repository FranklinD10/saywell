import DictationCore
import Foundation

/// The user's macros, with the ones that came inside this copy of the app.
enum MacroShelf {
    static func read() -> MacroList {
        var list = DictateLink.place.readMacros()
        if list.take(supplied) { try? DictateLink.place.writeMacros(list) }
        return list
    }

    /// A file that can be put into the app before it is installed. The public code comes without it.
    private static let supplied: [Macro] = {
        guard let url = Bundle.main.url(forResource: "OwnMacros", withExtension: "json"), let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([Macro].self, from: data)) ?? []
    }()
}
