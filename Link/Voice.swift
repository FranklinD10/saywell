import DictationCore
import Foundation
import TypingModel

extension DictateLink {
    /// The shared folder, or a folder of one's own for what has to be kept without one.
    static var place: KeyboardLink {
        link ?? KeyboardLink(directory: URL.applicationSupportDirectory.appendingPathComponent("link", isDirectory: true))
    }
}

extension WordSense {
    /// Judges words with the keyboard's own word model.
    init(_ english: EnglishTyping?) {
        guard let english else {
            self = .none
            return
        }
        self.init(
            support: { english.support(for: $0, after: $1, before: $2) },
            isWord: { word in word.split(separator: " ").allSatisfy { english.isWord(String($0)) } })
    }
}
