import UIKit

/// Cards in place of the keys: the texts that were copied, or the macros. A tap on one types it.
final class CardPanel: UIView, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
    struct Card: Equatable {
        let id: UUID
        var title = ""
        var text: String
        /// What to know before choosing it.
        var note = ""
        var isPinned = false
    }

    struct Content: Equatable {
        var title = ""
        var cards: [Card] = []
        /// Shown while there are none.
        var empty = ""
        /// Something to read, in place of the cards.
        var page: Page?
        var close = "ABC"
        /// The headings to choose from, in place of the title.
        var groups: [String] = []
        var group = 0
        /// The button at the end of the top row. nil when it could do nothing.
        var action: String?
        /// Whether a card can be pinned and deleted here.
        var canChange = false
        /// A button to copy it, in place of the pin.
        var copies = false
    }

    struct Page: Equatable {
        var lines: [String]
        var note: String
    }

    var content = Content() { didSet { if content != oldValue { show(before: oldValue) } } }
    var onPick: (UUID) -> Void = { _ in }
    var onPin: (UUID) -> Void = { _ in }
    var onDelete: (UUID) -> Void = { _ in }
    var onGroup: (Int) -> Void = { _ in }
    var onAction: () -> Void = {}
    /// Back to the letters.
    var onClose: () -> Void = {}

    private let grid: UICollectionView
    private let title = UILabel()
    private let empty = UILabel()
    private let page = UILabel()
    private let groups = ChipStrip()
    private let close = UIButton(type: .system)
    private let action = UIButton(type: .system)

    init() {
        let layout = UICollectionViewFlowLayout()
        layout.minimumInteritemSpacing = 8
        layout.minimumLineSpacing = 8
        layout.sectionInset = UIEdgeInsets(top: 2, left: 10, bottom: 8, right: 10)
        grid = CardGrid(frame: .zero, collectionViewLayout: layout)
        super.init(frame: .zero)
        grid.backgroundColor = .clear
        grid.dataSource = self
        grid.delegate = self
        grid.delaysContentTouches = false
        grid.alwaysBounceVertical = true
        grid.register(CardCell.self, forCellWithReuseIdentifier: "card")
        grid.accessibilityIdentifier = "cards"

        title.font = .systemFont(ofSize: 15, weight: .semibold)
        title.textColor = .secondaryLabel
        empty.font = .systemFont(ofSize: 16)
        empty.textColor = .secondaryLabel
        empty.textAlignment = .center
        empty.numberOfLines = 0
        page.numberOfLines = 0
        page.accessibilityIdentifier = "panelText"
        close.accessibilityIdentifier = "panelClose"
        close.addAction(UIAction { [weak self] _ in self?.onClose() }, for: .touchUpInside)
        action.accessibilityIdentifier = "panelAction"
        action.addAction(UIAction { [weak self] _ in self?.onAction() }, for: .touchUpInside)
        for button in [close, action] {
            button.titleLabel?.font = .systemFont(ofSize: 16, weight: .medium)
            button.tintColor = .label
            button.setContentHuggingPriority(.required, for: .horizontal)
            button.setContentCompressionResistancePriority(.required, for: .horizontal)
        }
        groups.onPick = { [weak self] index in self?.onGroup(index) }

        let top = UIStackView(arrangedSubviews: [close, title, groups, action])
        top.spacing = 14
        top.isLayoutMarginsRelativeArrangement = true
        top.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0, leading: 14, bottom: 0, trailing: 14)
        for view in [top, grid, empty, page] as [UIView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        // Just under required, as the keyboard has no height at all for a moment when it opens.
        let bottom = grid.bottomAnchor.constraint(equalTo: bottomAnchor)
        bottom.priority = UILayoutPriority(999)
        let pageBottom = page.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -6)
        pageBottom.priority = UILayoutPriority(999)
        NSLayoutConstraint.activate([
            top.leadingAnchor.constraint(equalTo: leadingAnchor),
            top.trailingAnchor.constraint(equalTo: trailingAnchor),
            top.topAnchor.constraint(equalTo: topAnchor),
            top.heightAnchor.constraint(equalToConstant: 40),
            grid.leadingAnchor.constraint(equalTo: leadingAnchor),
            grid.trailingAnchor.constraint(equalTo: trailingAnchor),
            grid.topAnchor.constraint(equalTo: top.bottomAnchor, constant: 2),
            bottom,
            empty.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 40),
            empty.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -40),
            empty.centerYAnchor.constraint(equalTo: grid.centerYAnchor),
            page.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18),
            page.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -18),
            page.topAnchor.constraint(equalTo: top.bottomAnchor, constant: 6),
            pageBottom,
        ])
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    private func show(before: Content) {
        title.text = content.title
        title.isHidden = !content.groups.isEmpty
        groups.isHidden = content.groups.isEmpty
        groups.show(content.groups, picked: content.group)
        empty.text = content.empty
        empty.isHidden = !content.cards.isEmpty || content.page != nil
        page.attributedText = content.page.map(Self.words)
        page.isHidden = content.page == nil
        close.setTitle(content.close, for: .normal)
        action.setTitle(content.action, for: .normal)
        action.isHidden = content.action == nil
        guard content.cards != before.cards || content.canChange != before.canChange || content.copies != before.copies else { return }
        grid.reloadData()
        if content.group != before.group || content.title != before.title { grid.setContentOffset(.zero, animated: false) }
    }

    /// The commands large, and below them what to check.
    private static func words(_ page: Page) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.paragraphSpacing = 6
        let words = NSMutableAttributedString(
            string: page.lines.joined(separator: "\n"),
            attributes: [.font: UIFont.systemFont(ofSize: 18, weight: .semibold), .foregroundColor: UIColor.label, .paragraphStyle: style])
        if !page.note.isEmpty {
            words.append(NSAttributedString(
                string: "\n" + page.note,
                attributes: [.font: UIFont.systemFont(ofSize: 16), .foregroundColor: UIColor.label, .paragraphStyle: style]))
        }
        return words
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        grid.collectionViewLayout.invalidateLayout()
    }

    func collectionView(_ grid: UICollectionView, numberOfItemsInSection section: Int) -> Int { content.cards.count }

    func collectionView(_ grid: UICollectionView, cellForItemAt index: IndexPath) -> UICollectionViewCell {
        let cell = grid.dequeueReusableCell(withReuseIdentifier: "card", for: index)
        guard let cell = cell as? CardCell else { return cell }
        let card = content.cards[index.item]
        cell.show(card, canChange: content.canChange, copies: content.copies)
        cell.onPin = { [weak self] in self?.onPin(card.id) }
        cell.onDelete = { [weak self] in self?.onDelete(card.id) }
        return cell
    }

    func collectionView(_ grid: UICollectionView, didSelectItemAt index: IndexPath) {
        guard content.cards.indices.contains(index.item) else { return }
        onPick(content.cards[index.item].id)
    }

    func collectionView(
        _ grid: UICollectionView, layout: UICollectionViewLayout, sizeForItemAt index: IndexPath
    ) -> CGSize {
        let width = max(grid.bounds.width - 20, 100)
        // Cards with a name are found by it, so they can be small. The others have to show their text.
        let isNamed = content.cards.contains { !$0.title.isEmpty }
        let columns = max(1, (width / (isNamed ? 225 : 300)).rounded(.down))
        let height: CGFloat = !isNamed ? 64 : (content.cards.contains { !$0.note.isEmpty } ? 78 : 54)
        return CGSize(width: ((width - 8 * (columns - 1)) / columns).rounded(.down), height: height)
    }
}

private final class CardCell: UICollectionViewCell {
    var onPin: () -> Void = {}
    var onDelete: () -> Void = {}
    private let title = UILabel()
    private let text = UILabel()
    private let note = UILabel()
    private let pin = UIButton(type: .system)
    private let trash = UIButton(type: .system)

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = .secondarySystemBackground
        contentView.layer.cornerRadius = 11
        title.font = .systemFont(ofSize: 15, weight: .semibold)
        title.textColor = .label
        text.textColor = .label
        text.accessibilityIdentifier = "cardText"
        title.accessibilityIdentifier = "cardTitle"
        note.font = .systemFont(ofSize: 12.5, weight: .medium)
        note.textColor = .label
        note.numberOfLines = 2
        note.accessibilityIdentifier = "cardNote"
        for (button, label, id) in [(pin, "Pin", "cardPin"), (trash, "Delete", "cardDelete")] {
            button.tintColor = .secondaryLabel
            button.accessibilityLabel = label
            button.accessibilityIdentifier = id
            button.widthAnchor.constraint(equalToConstant: 38).isActive = true
        }
        trash.setImage(Self.symbol("trash"), for: .normal)
        pin.addAction(UIAction { [weak self] _ in self?.onPin() }, for: .touchUpInside)
        trash.addAction(UIAction { [weak self] _ in self?.onDelete() }, for: .touchUpInside)
        let words = UIStackView(arrangedSubviews: [title, text, note])
        words.axis = .vertical
        words.spacing = 1
        words.isUserInteractionEnabled = false
        let row = UIStackView(arrangedSubviews: [words, pin, trash])
        row.alignment = .center
        row.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 12),
            row.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -4),
            row.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 4),
            row.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -4),
            pin.heightAnchor.constraint(equalTo: row.heightAnchor),
            trash.heightAnchor.constraint(equalTo: row.heightAnchor),
        ])
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    private static func symbol(_ name: String) -> UIImage? {
        UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: 15))
    }

    func show(_ card: CardPanel.Card, canChange: Bool, copies: Bool) {
        title.text = card.title
        title.isHidden = card.title.isEmpty
        // Only its beginning can be seen, and laying out a long text takes time.
        text.text = String(card.text.prefix(240)).replacingOccurrences(of: "\n", with: " ")
        text.font = .systemFont(ofSize: card.title.isEmpty ? 15 : 13.5)
        text.textColor = card.title.isEmpty ? .label : .secondaryLabel
        text.numberOfLines = !card.title.isEmpty ? 1 : (card.note.isEmpty ? 3 : 2)
        note.text = card.note
        note.isHidden = card.note.isEmpty
        pin.isHidden = !canChange
        trash.isHidden = !canChange
        pin.setImage(Self.symbol(copies ? "doc.on.doc" : (card.isPinned ? "pin.fill" : "pin")), for: .normal)
        pin.accessibilityIdentifier = copies ? "cardCopy" : "cardPin"
        pin.tintColor = card.isPinned ? KeyPad.accent : .secondaryLabel
        pin.accessibilityLabel = copies ? "Copy" : (card.isPinned ? "Unpin" : "Pin")
    }

    override var isHighlighted: Bool { didSet { contentView.alpha = isHighlighted ? 0.55 : 1 } }
}

/// Scrolls also when the finger starts on a pin or a bin, which are then not pressed.
private final class CardGrid: UICollectionView {
    override func touchesShouldCancel(in view: UIView) -> Bool { true }
}
