import CoreGraphics

/// How much of the screen the keyboard takes on an iPad.
public enum KeyboardSize: String, CaseIterable, Sendable {
    /// Only the bar with the mic and the tones, for a game that needs its screen.
    case bar
    /// Every key, but lower.
    case low
    /// About as big as Apple's.
    case full

    public var smaller: KeyboardSize? { self == .full ? .low : (self == .low ? .bar : nil) }
    public var bigger: KeyboardSize? { self == .bar ? .low : (self == .low ? .full : nil) }
}

/// How big the keys are: a phone's, or an iPad's.
public struct KeyMetrics: Equatable, Sendable {
    public var rowHeight: CGFloat
    public var rowGap: CGFloat
    public var keyGap: CGFloat
    public var letterSize: CGFloat
    public var cornerRadius: CGFloat
    /// The space above the first row and below the last.
    public var edge: CGFloat
    /// Keys where an iPad has them, with a second character on each letter. A phone instead shows
    /// a pressed letter enlarged above the finger.
    public var isTablet: Bool

    /// The four rows of keys with the space around them.
    public var height: CGFloat { 4 * rowHeight + 3 * rowGap + 2 * edge }

    public static let phone = KeyMetrics(
        rowHeight: 42, rowGap: 11, keyGap: 6, letterSize: 23, cornerRadius: 8, edge: 6, isTablet: false)
    static let low = KeyMetrics(
        rowHeight: 40, rowGap: 6, keyGap: 8, letterSize: 21, cornerRadius: 8, edge: 4, isTablet: true)

    /// The keys for a keyboard of this width. A phone on its side is wide but not tall, and an
    /// iPad's floating keyboard is narrow: both keep the phone's keys.
    public static func fitting(width: CGFloat, screen: CGSize, size: KeyboardSize = .full) -> KeyMetrics {
        let short = min(screen.width, screen.height)
        guard width >= 600, short >= 600 else { return phone }
        guard size == .full else { return low }
        // On its side an iPad has wide keys, which look and feel flat unless they are higher too.
        return screen.width > screen.height
            ? KeyMetrics(
                rowHeight: min(max((short * 0.081).rounded(), 60), 72), rowGap: 10, keyGap: 11, letterSize: 28, cornerRadius: 11, edge: 7,
                isTablet: true)
            : KeyMetrics(rowHeight: 56, rowGap: 9, keyGap: 9, letterSize: 26, cornerRadius: 10, edge: 6, isTablet: true)
    }
}
