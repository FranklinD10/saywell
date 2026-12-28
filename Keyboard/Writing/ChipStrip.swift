import UIKit

/// Short texts in a row that scrolls, each a button: the answers to a blank, or the groups of macros.
final class ChipStrip: UIScrollView {
    var onPick: (Int) -> Void = { _ in }
    private let row = UIStackView()
    private var titles: [String] = []

    init() {
        super.init(frame: .zero)
        showsHorizontalScrollIndicator = false
        delaysContentTouches = false
        row.spacing = 6
        row.alignment = .center
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: contentLayoutGuide.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: contentLayoutGuide.trailingAnchor),
            row.topAnchor.constraint(equalTo: contentLayoutGuide.topAnchor),
            row.bottomAnchor.constraint(equalTo: contentLayoutGuide.bottomAnchor),
            row.heightAnchor.constraint(equalTo: frameLayoutGuide.heightAnchor),
        ])
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func touchesShouldCancel(in view: UIView) -> Bool { true }

    func show(_ new: [String], picked: Int? = nil) {
        if new != titles {
            titles = new
            row.arrangedSubviews.forEach { $0.removeFromSuperview() }
            for (index, title) in new.enumerated() { row.addArrangedSubview(chip(title, index)) }
            contentOffset = .zero
        }
        for (index, view) in row.arrangedSubviews.enumerated() {
            guard let button = view as? UIButton else { continue }
            button.configuration?.baseBackgroundColor = index == picked ? KeyPad.accent : .tertiarySystemFill
            button.configuration?.baseForegroundColor = index == picked ? .black : .label
            button.accessibilityTraits = index == picked ? [.button, .selected] : .button
        }
    }

    private func chip(_ title: String, _ index: Int) -> UIButton {
        var look = UIButton.Configuration.filled()
        look.cornerStyle = .capsule
        look.contentInsets = NSDirectionalEdgeInsets(top: 7, leading: 13, bottom: 7, trailing: 13)
        look.attributedTitle = AttributedString(
            title, attributes: AttributeContainer([.font: UIFont.systemFont(ofSize: 15, weight: .medium)]))
        look.titleLineBreakMode = .byTruncatingTail
        let button = UIButton(configuration: look, primaryAction: UIAction { [weak self] _ in self?.onPick(index) })
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        button.widthAnchor.constraint(lessThanOrEqualToConstant: 260).isActive = true
        return button
    }
}
