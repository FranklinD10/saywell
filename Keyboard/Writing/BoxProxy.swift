import DictationCore
import UIKit

/// Lets the keys, the corrections and the dictation write in the keyboard's own box, exactly as
/// they do in the box of an app.
final class BoxProxy: NSObject, UITextDocumentProxy {
    private let read: () -> BoxText
    private let change: ((inout BoxText) -> Void) -> Void

    init(read: @escaping () -> BoxText, change: @escaping ((inout BoxText) -> Void) -> Void) {
        self.read = read
        self.change = change
    }

    var documentContextBeforeInput: String? { read().before }
    var documentContextAfterInput: String? { read().after }
    /// A blank is there to be filled in, not to be rewritten.
    var selectedText: String? {
        let box = read()
        return box.selected.isEmpty || box.selectedBlank != nil ? nil : box.selected
    }
    var documentInputMode: UITextInputMode? { nil }
    let documentIdentifier = UUID()
    var hasText: Bool { !read().isEmpty }

    func adjustTextPosition(byCharacterOffset offset: Int) { change { $0.move(by: offset) } }
    func insertText(_ text: String) { change { $0.insert(text) } }
    func deleteBackward() { change { $0.deleteBackward() } }
    func setMarkedText(_ markedText: String, selectedRange: NSRange) {}
    func unmarkText() {}

    // A command has to stay as it is typed. Anything else is a message like in any other app, also
    // when it is for a game, which turns these helps off in its own box.
    var autocapitalizationType: UITextAutocapitalizationType {
        get { read().isCommand ? .none : .sentences }
        set {}
    }
    var autocorrectionType: UITextAutocorrectionType {
        get { read().isCommand ? .no : .default }
        set {}
    }
    /// Not every game can show curly quotes.
    var smartQuotesType: UITextSmartQuotesType {
        get { .no }
        set {}
    }
}
