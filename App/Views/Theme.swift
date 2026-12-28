import DictationCore
import SwiftUI
import UIKit

/// The FrApps look: the logo's sky blue on charcoal, and cool white paper in light mode,
/// following the device. Blue fills buttons and bars; blue text uses `accentText`, a deeper blue
/// on paper so it stays readable.
enum Theme {
    static let background = adaptive(light: 0xF1F5F9, dark: 0x14181D)
    static let surface = adaptive(light: 0xFFFFFF, dark: 0x222831)
    /// The scribe's floor on a half-open iPhone Duo.
    static let floor = adaptive(light: 0xE2E9F0, dark: 0x222831)
    static let hairline = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.07) : UIColor(white: 0.07, alpha: 0.08)
    })
    static let text = adaptive(light: 0x222831, dark: 0xF1F5F9)
    static let secondary = adaptive(light: 0x5C6672, dark: 0x9BA6B2)
    /// Fills: buttons, bars, progress. The same blue in both modes.
    static let accent = Color(hex: 0x4FC8F7)
    /// Blue for text, icons and switches.
    static let accentText = adaptive(light: 0x0A74A0, dark: 0x7AD7FB)
    /// Charcoal on a blue fill, in both modes.
    static let onAccent = Color(hex: 0x14181D)
    /// The logo's ring of circles.
    static let ring = adaptive(light: 0x8A949F, dark: 0x6B7682)

    /// The charcoal card on the home page, the same in both modes.
    static var hero: LinearGradient {
        LinearGradient(
            colors: [Color(hex: 0x364150), Color(hex: 0x1B2027)], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
    static let onHero = Color(hex: 0xF1F5F9)
    static let onHeroSecondary = Color(hex: 0xA9B4C0)

    /// Headings and dictated words: Apple's rounded letters. Everything else stays in SF.
    static func display(_ size: CGFloat, weight: Font.Weight = .medium) -> Font {
        .system(size: size, weight: weight, design: .rounded)
    }

    private static func adaptive(light: UInt32, dark: UInt32) -> Color {
        Color(uiColor: UIColor { traits in
            UIColor(hex: traits.userInterfaceStyle == .dark ? dark : light)
        })
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(uiColor: UIColor(hex: hex))
    }
}

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

extension Dictation.CleanupStatus {
    /// A short label for results that were not fully cleaned. nil when there is nothing to flag.
    var flag: String? {
        switch self {
        case .cleaned: nil
        case .partlyCleaned: "Partly cleaned"
        case .uncleaned, .pending: "Not cleaned"
        }
    }
}

