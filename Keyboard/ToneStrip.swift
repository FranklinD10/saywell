import DictationCore
import UIKit

/// The tones in a row, which scrolls when the user's own don't fit any more.
final class ToneStrip: UIScrollView {
    var onPick: (Tone) -> Void = { _ in }
    private let row = UIStackView()
    private var buttons: [(tone: Tone, button: UIButton)] = []
    private var picked: Tone?

    init() {
        super.init(frame: .zero)
        showsHorizontalScrollIndicator = false
        // A tap reaches the button at once, and a drag that starts on one still scrolls.
        delaysContentTouches = false
        row.spacing = 6
        row.alignment = .center
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        // As wide as its buttons while there is room for them.
        let snug = widthAnchor.constraint(equalTo: row.widthAnchor)
        snug.priority = UILayoutPriority(998)
        NSLayoutConstraint.activate([
            snug,
            row.leadingAnchor.constraint(equalTo: contentLayoutGuide.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: contentLayoutGuide.trailingAnchor),
            row.topAnchor.constraint(equalTo: contentLayoutGuide.topAnchor),
            row.bottomAnchor.constraint(equalTo: contentLayoutGuide.bottomAnchor),
            row.heightAnchor.constraint(equalTo: frameLayoutGuide.heightAnchor),
        ])
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func touchesShouldCancel(in view: UIView) -> Bool { true }

    func show(_ tones: [Tone], picked: Tone, isEnabled: Bool) {
        if buttons.map(\.tone) != tones { build(tones) }
        for (tone, button) in buttons {
            let isPicked = tone == picked
            button.configuration?.baseBackgroundColor = isPicked ? KeyPad.accent : .tertiarySystemFill
            button.configuration?.baseForegroundColor = isPicked ? .black : .label
            button.isEnabled = isEnabled
            button.accessibilityTraits = isPicked ? [.button, .selected] : .button
        }
        guard picked != self.picked else { return }
        self.picked = picked
        setNeedsLayout()
        layoutIfNeeded()
        if let button = buttons.first(where: { $0.tone == picked })?.button {
            scrollRectToVisible(button.frame.insetBy(dx: -24, dy: 0), animated: window != nil)
        }
    }

    private func build(_ tones: [Tone]) {
        row.arrangedSubviews.forEach { $0.removeFromSuperview() }
        picked = nil
        buttons = tones.map { tone in
            var look = UIButton.Configuration.filled()
            look.cornerStyle = .capsule
            look.contentInsets = NSDirectionalEdgeInsets(top: 7, leading: 13, bottom: 7, trailing: 13)
            look.attributedTitle = AttributedString(
                tone.title, attributes: AttributeContainer([.font: UIFont.systemFont(ofSize: 15, weight: .medium)]))
            look.titleLineBreakMode = .byTruncatingTail
            let button = UIButton(configuration: look, primaryAction: UIAction { [weak self] _ in self?.onPick(tone) })
            button.accessibilityIdentifier = "tone-\(tone.key)"
            button.setContentCompressionResistancePriority(.required, for: .horizontal)
            button.setContentHuggingPriority(.required, for: .horizontal)
            row.addArrangedSubview(button)
            return (tone, button)
        }
    }
}
