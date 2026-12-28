import CoreGraphics

/// How big the keys are: a phone's, or an iPad's.
public struct KeyMetrics: Equatable, Sendable {
    public var rowHeight: CGFloat
    public var rowGap: CGFloat
    public var keyGap: CGFloat
    public var letterSize: CGFloat
    public var cornerRadius: CGFloat
    /// Phone keyboards show a pressed letter enlarged above the finger. iPad keyboards don't.
    public var enlargesLetters: Bool

    /// The four rows of keys with the space around them.
    public var height: CGFloat { 4 * rowHeight + 3 * rowGap + 12 }

    public static let phone = KeyMetrics(
        rowHeight: 42, rowGap: 11, keyGap: 6, letterSize: 23, cornerRadius: 8, enlargesLetters: true)
    static let tablet = KeyMetrics(
        rowHeight: 54, rowGap: 9, keyGap: 9, letterSize: 26, cornerRadius: 11, enlargesLetters: false)

    /// The keys for a keyboard of this width. A phone on its side is wide but not tall, and an
    /// iPad's floating keyboard is narrow: both keep the phone's keys.
    public static func fitting(width: CGFloat, screen: CGSize) -> KeyMetrics {
        guard width >= 600, min(screen.width, screen.height) >= 600 else { return phone }
        var keys = tablet
        if screen.width > screen.height { keys.rowHeight = 58 }
        return keys
    }
}
