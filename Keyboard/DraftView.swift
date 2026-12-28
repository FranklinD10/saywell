import UIKit

/// The finished text, shown in place of the keys before any of it goes into the box.
final class DraftView: UIView {
    struct Content: Equatable {
        var text = ""
        var note = ""
        /// Another tone is being made.
        var isWorking = false
        /// Return sends the message in this box, so that can be done from here.
        var canSend = false
        var hasExactWords = false
    }

    var content = Content() { didSet { if content != oldValue { show(before: oldValue) } } }
    var onPut: () -> Void = {}
    var onSend: () -> Void = {}
    var onExactWords: () -> Void = {}
    var onThrowAway: () -> Void = {}

    private let words = UITextView()
    private let note = UILabel()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let put = UIButton(type: .custom)
    private let send = UIButton(type: .custom)
    private let exact = UIButton(type: .custom)
    private let throwAway = UIButton(type: .custom)

    init() {
        super.init(frame: .zero)
        words.isEditable = false
        words.isSelectable = false
        words.backgroundColor = .secondarySystemBackground
        words.layer.cornerRadius = 12
        words.textContainerInset = UIEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)
        words.font = .systemFont(ofSize: 19)
        words.textColor = .label
        words.accessibilityIdentifier = "draftText"

        note.font = .preferredFont(forTextStyle: .footnote)
        note.textColor = .secondaryLabel
        note.numberOfLines = 2
        note.adjustsFontSizeToFitWidth = true
        note.minimumScaleFactor = 0.8
        note.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        note.setContentHuggingPriority(.defaultLow, for: .horizontal)
        note.accessibilityIdentifier = "draftNote"
        spinner.hidesWhenStopped = true

        set(up: throwAway, "Throw away", symbol: "trash", id: "draftThrowAway") { [weak self] in self?.onThrowAway() }
        set(up: exact, "My exact words", symbol: "arrow.uturn.backward", id: "draftExact") { [weak self] in self?.onExactWords() }
        set(up: put, "Put it in", symbol: "text.insert", id: "draftPut") { [weak self] in self?.onPut() }
        set(up: send, "Send", symbol: "paperplane.fill", id: "draftSend") { [weak self] in self?.onSend() }

        let buttons = UIStackView(arrangedSubviews: [throwAway, exact, spinner, note, put, send])
        buttons.spacing = 8
        buttons.alignment = .center
        let stack = UIStackView(arrangedSubviews: [words, buttons])
        stack.axis = .vertical
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        // Just under required, as the keyboard has no height at all for a moment when it opens.
        let bottom = stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4)
        bottom.priority = UILayoutPriority(999)
        let tall = buttons.heightAnchor.constraint(equalToConstant: 42)
        tall.priority = UILayoutPriority(998)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            bottom, tall,
        ])
        show(before: Content())
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    private func set(up button: UIButton, _ title: String, symbol: String, id: String, action: @escaping () -> Void) {
        var look = UIButton.Configuration.filled()
        look.cornerStyle = .capsule
        look.image = UIImage(systemName: symbol)
        look.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: 14, weight: .medium)
        look.imagePadding = 6
        look.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 14, bottom: 10, trailing: 14)
        look.attributedTitle = AttributedString(
            title, attributes: AttributeContainer([.font: UIFont.systemFont(ofSize: 16, weight: .medium)]))
        look.titleLineBreakMode = .byTruncatingTail
        look.baseBackgroundColor = .tertiarySystemFill
        look.baseForegroundColor = .label
        button.configuration = look
        button.accessibilityIdentifier = id
        button.accessibilityLabel = title
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.addAction(UIAction { _ in action() }, for: .touchUpInside)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // A phone and the floating keyboard have no room for the words on these two.
        let isNarrow = bounds.width < 600
        for (button, title) in [(throwAway, "Throw away"), (exact, "My exact words")] {
            let wanted: AttributedString? = isNarrow
                ? nil : AttributedString(title, attributes: AttributeContainer([.font: UIFont.systemFont(ofSize: 16, weight: .medium)]))
            if (button.configuration?.attributedTitle == nil) != isNarrow { button.configuration?.attributedTitle = wanted }
        }
    }

    private func show(before: Content) {
        if words.text != content.text {
            words.text = content.text
            // The end of a long text is what was added last.
            let isLonger = !before.text.isEmpty && content.text.hasPrefix(before.text)
            words.scrollRangeToVisible(NSRange(location: isLonger ? (content.text as NSString).length : 0, length: 0))
        }
        words.alpha = content.isWorking ? 0.45 : 1
        content.isWorking ? spinner.startAnimating() : spinner.stopAnimating()
        note.text = content.note
        send.isHidden = !content.canSend
        for (button, isMain) in [(put, !content.canSend), (send, true)] {
            button.isEnabled = !content.isWorking
            button.configuration?.baseBackgroundColor = isMain ? KeyPad.accent : .tertiarySystemFill
            button.configuration?.baseForegroundColor = isMain ? .black : .label
        }
        exact.isEnabled = content.hasExactWords && !content.isWorking
    }
}
