import DictationCore
import UIKit

/// The box above the keys where a message is written before any of it goes into the app.
///
/// It draws the cursor and the selection itself and never becomes the first responder. That stays
/// with the app: a game may close its chat the moment it loses it.
final class WritingBoxView: UIView {
    /// What the big button does now.
    enum Main: Equatable {
        /// Goes to the next blank.
        case next
        /// Puts the message in the app and presses Return there.
        case send
        /// Wants a second tap, as the command can't easily be undone.
        case sure
        /// Only puts it in the app.
        case put
    }

    struct Content: Equatable {
        var box = BoxText()
        var main = Main.put
        /// Another tone is being made of the text.
        var isWorking = false
    }

    var content = Content() { didSet { if content != oldValue { show() } } }
    /// Puts the cursor in a place, or selects what is between two.
    var onSelect: (Int, Int) -> Void = { _, _ in }
    var onSelectWord: (Int) -> Void = { _ in }
    var onSelectAll: () -> Void = {}
    /// A character back or forward.
    var onStep: (Int) -> Void = { _ in }
    var onClear: () -> Void = {}
    var onCopy: () -> Void = {}
    var onPaste: () -> Void = {}
    var onPut: () -> Void = {}
    var onMain: () -> Void = {}
    /// `height` changed.
    var onHeight: () -> Void = {}

    /// As high as the text needs, up to three lines.
    private(set) var height: CGFloat = 50

    private static let font = UIFont.systemFont(ofSize: 18)
    private let words = UITextView(usingTextLayoutManager: false)
    private let field = UIView()
    private let hint = UILabel()
    private let clear = UIButton(type: .system)
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let back = UIButton(type: .system)
    private let forward = UIButton(type: .system)
    private let copyButton = UIButton(type: .custom)
    private let pasteButton = UIButton(type: .custom)
    private let putButton = UIButton(type: .custom)
    private let mainButton = UIButton(type: .custom)
    private let row = UIStackView()

    private let cursor = UIView()
    private let startHandle = SelectionHandle(isStart: true)
    private let endHandle = SelectionHandle(isStart: false)
    /// The end of the selection that stays while the other one is dragged.
    private var anchor = 0
    private var isDraggingStart = false
    private var taps = (count: 0, at: Date.distantPast, place: CGPoint.zero)
    private var stepping: Timer?

    init() {
        super.init(frame: .zero)
        words.isEditable = false
        words.isSelectable = false
        words.backgroundColor = .clear
        words.font = Self.font
        words.textContainerInset = UIEdgeInsets(top: 10, left: 8, bottom: 10, right: 4)
        words.showsVerticalScrollIndicator = false
        words.contentInsetAdjustmentBehavior = .never
        words.accessibilityIdentifier = "boxText"
        words.accessibilityLabel = "Your message"
        field.backgroundColor = .secondarySystemBackground
        field.layer.cornerRadius = 12
        field.layer.borderWidth = 1

        hint.text = "Speak or type here first"
        hint.font = Self.font
        hint.textColor = .placeholderText
        hint.isUserInteractionEnabled = false

        clear.setImage(
            UIImage(systemName: "xmark.circle.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 17)), for: .normal)
        clear.tintColor = .secondaryLabel
        clear.accessibilityLabel = "Clear"
        clear.accessibilityIdentifier = "boxClear"
        clear.addAction(UIAction { [weak self] _ in self?.onClear() }, for: .touchUpInside)
        spinner.hidesWhenStopped = true

        cursor.backgroundColor = KeyPad.accent
        cursor.layer.cornerRadius = 1.25
        cursor.isUserInteractionEnabled = false
        blink()
        words.addSubview(cursor)
        for handle in [startHandle, endHandle] {
            words.addSubview(handle)
            handle.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(dragHandle(_:))))
        }
        words.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped(_:))))
        let press = UILongPressGestureRecognizer(target: self, action: #selector(dragCursor(_:)))
        press.minimumPressDuration = 0.25
        words.addGestureRecognizer(press)

        setUp(step: back, "chevron.left", "Cursor left", "boxBack", by: -1)
        setUp(step: forward, "chevron.right", "Cursor right", "boxForward", by: 1)
        setUp(copyButton, "doc.on.doc", "Copy", "boxCopy") { [weak self] in self?.onCopy() }
        setUp(pasteButton, "doc.on.clipboard", "Paste", "boxPaste") { [weak self] in self?.onPaste() }
        setUp(putButton, "text.insert", "Put it in", "boxPut") { [weak self] in self?.onPut() }
        setUp(mainButton, "paperplane.fill", "Send", "boxMain") { [weak self] in self?.onMain() }
        mainButton.configuration?.baseBackgroundColor = KeyPad.accent
        mainButton.configuration?.baseForegroundColor = .black

        for view in [words, hint, clear, spinner] as [UIView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            field.addSubview(view)
        }
        for view in [back, field, forward, copyButton, pasteButton, putButton, mainButton] { row.addArrangedSubview(view) }
        row.spacing = 6
        row.alignment = .center
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        // Just under required, as the keyboard has no size at all for a moment when it opens.
        let near = UILayoutPriority(998)
        let limits = [
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            row.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
            field.heightAnchor.constraint(equalTo: row.heightAnchor),
            words.leadingAnchor.constraint(equalTo: field.leadingAnchor),
            words.trailingAnchor.constraint(equalTo: clear.leadingAnchor),
            words.topAnchor.constraint(equalTo: field.topAnchor),
            words.bottomAnchor.constraint(equalTo: field.bottomAnchor),
            hint.leadingAnchor.constraint(equalTo: field.leadingAnchor, constant: 14),
            hint.trailingAnchor.constraint(lessThanOrEqualTo: clear.leadingAnchor),
            hint.centerYAnchor.constraint(equalTo: field.centerYAnchor),
            clear.trailingAnchor.constraint(equalTo: field.trailingAnchor),
            clear.topAnchor.constraint(equalTo: field.topAnchor),
            clear.widthAnchor.constraint(equalToConstant: 40),
            clear.heightAnchor.constraint(equalToConstant: 42),
            spinner.centerXAnchor.constraint(equalTo: field.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: field.centerYAnchor),
            back.widthAnchor.constraint(equalToConstant: 38),
            forward.widthAnchor.constraint(equalToConstant: 38),
            back.heightAnchor.constraint(equalToConstant: 42),
            forward.heightAnchor.constraint(equalToConstant: 42),
            mainButton.heightAnchor.constraint(equalToConstant: 40),
        ]
        for limit in limits { limit.priority = near }
        NSLayoutConstraint.activate(limits)
        colourBorder()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (box: WritingBoxView, _) in box.colourBorder() }
        show()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    private func colourBorder() {
        field.layer.borderColor = KeyPad.accent.resolvedColor(with: traitCollection).withAlphaComponent(0.7).cgColor
    }

    private func setUp(_ button: UIButton, _ symbol: String, _ title: String, _ id: String, action: @escaping () -> Void) {
        var look = UIButton.Configuration.filled()
        look.cornerStyle = .capsule
        look.image = UIImage(systemName: symbol)
        look.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: 14, weight: .medium)
        look.imagePadding = 6
        look.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12)
        look.titleLineBreakMode = .byTruncatingTail
        look.baseBackgroundColor = .tertiarySystemFill
        look.baseForegroundColor = .label
        button.configuration = look
        button.accessibilityIdentifier = id
        button.accessibilityLabel = title
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        button.addAction(UIAction { _ in action() }, for: .touchUpInside)
    }

    private func setTitle(_ title: String?, on button: UIButton) {
        guard button.configuration?.title != title else { return }
        button.configuration?.attributedTitle = title.map {
            AttributedString($0, attributes: AttributeContainer([.font: UIFont.systemFont(ofSize: 16, weight: .medium)]))
        }
    }

    // MARK: The arrows

    /// One step for a tap, and one after the other while it is held.
    private func setUp(step button: UIButton, _ symbol: String, _ label: String, _ id: String, by offset: Int) {
        button.setImage(
            UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .semibold)), for: .normal)
        button.tintColor = .label
        button.accessibilityLabel = label
        button.accessibilityIdentifier = id
        button.addAction(UIAction { [weak self] _ in self?.startStepping(offset) }, for: .touchDown)
        button.addAction(
            UIAction { [weak self] _ in self?.stopStepping() }, for: [.touchUpInside, .touchUpOutside, .touchCancel, .touchDragExit])
    }

    private func startStepping(_ offset: Int) {
        stopStepping()
        onStep(offset)
        var count = 0
        stepping = Timer.scheduledTimer(withTimeInterval: 0.07, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                count += 1
                if count > 5 { self?.onStep(offset) }
            }
        }
    }

    func stopStepping() {
        stepping?.invalidate()
        stepping = nil
    }

    // MARK: Showing

    override func layoutSubviews() {
        super.layoutSubviews()
        // A phone and the floating keyboard have no room for all of it.
        let (isNarrow, isRoomy) = (bounds.width < 600, bounds.width >= 900)
        for button in [back, forward, copyButton, pasteButton] { button.isHidden = isNarrow }
        setTitle(isRoomy ? "Copy" : nil, on: copyButton)
        setTitle(isRoomy ? "Paste" : nil, on: pasteButton)
        putButton.isHidden = isNarrow || content.main == .put
        row.layoutIfNeeded()
        measure()
        placeCursor()
    }

    private func show() {
        let box = content.box
        let accent = KeyPad.accent
        let text = NSMutableAttributedString(string: box.text, attributes: [.font: Self.font, .foregroundColor: UIColor.label])
        for blank in box.blanks { text.addAttribute(.backgroundColor, value: accent.withAlphaComponent(0.22), range: NSRange(blank.range)) }
        if !box.selected.isEmpty { text.addAttribute(.backgroundColor, value: accent.withAlphaComponent(0.55), range: NSRange(box.selection)) }
        words.textStorage.setAttributedString(text)
        words.alpha = content.isWorking ? 0.45 : 1
        content.isWorking ? spinner.startAnimating() : spinner.stopAnimating()
        hint.isHidden = !box.isEmpty
        clear.isHidden = box.isEmpty
        let (title, symbol) = switch content.main {
        case .next: ("Next", "arrow.right.to.line")
        case .send: ("Send", "paperplane.fill")
        case .sure: ("Sure?", "exclamationmark.triangle.fill")
        case .put: ("Put it in", "text.insert")
        }
        if mainButton.accessibilityLabel != title || mainButton.configuration?.title == nil {
            setTitle(title, on: mainButton)
            mainButton.configuration?.image = UIImage(systemName: symbol)
            mainButton.accessibilityLabel = title
            mainButton.configuration?.baseBackgroundColor = content.main == .sure ? .systemOrange : accent
        }
        let hidesPut = bounds.width < 600 || content.main == .put
        if putButton.isHidden != hidesPut { putButton.isHidden = hidesPut }
        measure()
        placeCursor()
    }

    private func measure() {
        let width = words.bounds.width - words.textContainerInset.left - words.textContainerInset.right
            - 2 * words.textContainer.lineFragmentPadding
        guard width > 40 else { return }
        let text = content.box.text
        // An empty last line counts as well.
        let shown = text.isEmpty || text.last?.isNewline == true ? text + " " : text
        let needed = (shown as NSString).boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: Self.font], context: nil
        ).height
        let lines = min(max((needed / Self.font.lineHeight).rounded(), 1), 3)
        let new = (lines * Self.font.lineHeight).rounded(.up) + 26 + 2
        guard abs(new - height) > 1 else { return }
        height = new
        onHeight()
    }

    private func placeCursor() {
        let box = content.box
        let range = box.selection
        let end = place(of: range.upperBound)
        cursor.isHidden = !range.isEmpty || content.isWorking
        cursor.frame = CGRect(x: end.minX - 1, y: end.minY, width: 2.5, height: end.height)
        let hasHandles = !range.isEmpty && box.selectedBlank == nil && !content.isWorking
        startHandle.isHidden = !hasHandles
        endHandle.isHidden = !hasHandles
        let start = place(of: range.lowerBound)
        if hasHandles {
            startHandle.frame = start.insetBy(dx: -18, dy: -10)
            endHandle.frame = end.insetBy(dx: -18, dy: -10)
        }
        words.scrollRectToVisible((isDraggingStart ? start : end).insetBy(dx: 0, dy: -8), animated: false)
    }

    /// Where the cursor stands before a character, or after the last one.
    private func place(of offset: Int) -> CGRect {
        let (manager, container) = (words.layoutManager, words.textContainer)
        manager.ensureLayout(for: container)
        let length = words.textStorage.length
        var line = CGRect(x: 0, y: 0, width: 0, height: Self.font.lineHeight)
        var x = container.lineFragmentPadding
        if offset < length {
            let glyph = manager.glyphIndexForCharacter(at: offset)
            line = manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            x = line.minX + manager.location(forGlyphAt: glyph).x
        } else if length > 0 {
            if manager.extraLineFragmentRect.height > 0 {
                line = manager.extraLineFragmentRect
            } else {
                let glyph = manager.glyphIndexForCharacter(at: length - 1)
                line = manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
                x = manager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container).maxX
            }
        }
        return CGRect(
            x: min(x, container.size.width) + words.textContainerInset.left, y: line.minY + words.textContainerInset.top, width: 1,
            height: line.height)
    }

    private func blink() {
        let blink = CABasicAnimation(keyPath: "opacity")
        blink.fromValue = 1
        blink.toValue = 0
        blink.duration = 0.5
        blink.beginTime = CACurrentMediaTime() + 0.4
        blink.autoreverses = true
        blink.repeatCount = .infinity
        blink.isRemovedOnCompletion = false
        cursor.layer.add(blink, forKey: "blink")
    }

    // MARK: Touches

    private func offset(at point: CGPoint) -> Int {
        let length = words.textStorage.length
        guard length > 0 else { return 0 }
        let inside = CGPoint(x: point.x - words.textContainerInset.left, y: max(0, point.y - words.textContainerInset.top))
        var part: CGFloat = 0
        let character = words.layoutManager.characterIndex(
            for: inside, in: words.textContainer, fractionOfDistanceBetweenInsertionPoints: &part)
        // A tap behind a line that was broken by hand stays on that line.
        let isBreak = character < length && (words.textStorage.string as NSString).character(at: character) == 10
        if isBreak, words.layoutManager.extraLineFragmentRect.height == 0 || inside.y < words.layoutManager.extraLineFragmentRect.minY {
            return character
        }
        return min(character + (part > 0.5 ? 1 : 0), length)
    }

    /// The first tap puts the cursor there, a second one selects the word, and a third one everything.
    @objc private func tapped(_ tap: UITapGestureRecognizer) {
        let point = tap.location(in: words)
        let isAgain = Date.now.timeIntervalSince(taps.at) < 0.4 && hypot(point.x - taps.place.x, point.y - taps.place.y) < 24
        taps = (isAgain ? taps.count + 1 : 1, .now, point)
        isDraggingStart = false
        let place = offset(at: point)
        switch taps.count {
        case 1: onSelect(place, place)
        case 2: onSelectWord(max(0, place - (place == words.textStorage.length ? 1 : 0)))
        default: onSelectAll()
        }
    }

    /// Held for a moment, the finger takes the cursor along.
    @objc private func dragCursor(_ press: UILongPressGestureRecognizer) {
        guard press.state == .began || press.state == .changed else { return }
        isDraggingStart = false
        let place = offset(at: press.location(in: words))
        onSelect(place, place)
    }

    @objc private func dragHandle(_ pan: UIPanGestureRecognizer) {
        let isStart = pan.view === startHandle
        if pan.state == .began {
            let range = content.box.selection
            anchor = isStart ? range.upperBound : range.lowerBound
        }
        guard pan.state == .began || pan.state == .changed else {
            isDraggingStart = false
            return
        }
        let place = offset(at: pan.location(in: words))
        // Something always stays selected, or the handles would go away under the finger.
        guard place != anchor else { return }
        isDraggingStart = place < anchor
        onSelect(anchor, place)
    }
}

/// The ball at an end of the selection, with room around it for a finger.
private final class SelectionHandle: UIView {
    private let isStart: Bool
    private let ball = UIView()
    private let line = UIView()

    init(isStart: Bool) {
        self.isStart = isStart
        super.init(frame: .zero)
        for view in [line, ball] {
            view.backgroundColor = KeyPad.accent
            addSubview(view)
        }
        ball.layer.cornerRadius = 5.5
        isHidden = true
        isAccessibilityElement = true
        accessibilityLabel = isStart ? "Start of the selection" : "End of the selection"
        accessibilityIdentifier = isStart ? "boxStart" : "boxEnd"
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        line.frame = CGRect(x: bounds.midX - 1, y: 8, width: 2, height: max(0, bounds.height - 16))
        ball.frame = CGRect(x: bounds.midX - 5.5, y: isStart ? 1 : bounds.height - 12, width: 11, height: 11)
    }
}
