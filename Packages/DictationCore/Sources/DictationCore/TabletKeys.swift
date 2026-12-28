import CoreGraphics

public enum KeyboardFace: Equatable, Sendable { case letters, numbers, symbols }

public enum KeyboardKey: Equatable, Sendable {
    case character(String)
    case shift, delete, space, ret
    case face(KeyboardFace)
    /// Deletes the word before the cursor (a flick left on delete, or delete held long).
    case deleteWord
    /// Moves the cursor by this many characters (dragging on the space bar).
    case moveCursor(Int)
    /// Opens the emoji panel.
    case emoji
    /// Goes to another keyboard. iOS wants its own kind of button for that, which lies over this key.
    case globe
    /// Puts the keyboard away.
    case hide
}

public struct PlacedKey: Equatable, Sendable {
    public let key: KeyboardKey
    public var frame: CGRect

    public init(key: KeyboardKey, frame: CGRect) {
        self.key = key
        self.frame = frame
    }
}

/// An iPad's keys where Apple's keyboard has them: delete ends the first row and return the second,
/// there is a shift key on both sides, and comma and full stop sit among the letters.
public enum TabletKeys {
    /// What a short pull down on a key types, so that numbers need no other set of keys.
    public static func pulledDown(_ text: String) -> String? { second[text] }

    private static let second = Dictionary(
        uniqueKeysWithValues: zip("qwertyuiopasdfghjklzxcvbnm,.", "1234567890@#$&*()'\"%-+=/;:!?").map { (String($0), String($1)) })

    /// Whether a finger that went down from a letter is on its way to another one, so that it draws
    /// a word. The key below is only half a key to the side.
    public static func isGlide(across: CGFloat, down: CGFloat, keyWidth: CGFloat, rowHeight: CGFloat) -> Bool {
        let across = abs(across)
        return across > keyWidth * 0.6 || (across > keyWidth * 0.35 && down > rowHeight * 0.7)
    }

    /// Four rows, each from edge to edge. `margin` is the space at both sides.
    public static func rows(
        face: KeyboardFace, hasGlobe: Bool, width: CGFloat, margin: CGFloat, metrics: KeyMetrics
    ) -> [[PlacedKey]] {
        let room = width - 2 * margin
        let gap = metrics.keyGap
        // Ten letters and a slightly wider delete key.
        let unit = (room - 10 * gap) / 11.25
        guard unit > 0 else { return [] }

        /// Keys from left to right. The one without a width takes what the others leave.
        func row(_ index: Int, startingAt start: CGFloat = 0, _ keys: [(key: KeyboardKey, width: CGFloat?)]) -> [PlacedKey] {
            let taken = keys.reduce(0) { $0 + ($1.width ?? 0) } + CGFloat(keys.count - 1) * gap
            let y = metrics.edge + CGFloat(index) * (metrics.rowHeight + metrics.rowGap)
            var x = margin + start
            return keys.map { key, width in
                let width = width ?? (room - start - taken)
                defer { x += width + gap }
                return PlacedKey(key: key, frame: CGRect(x: x, y: y, width: width, height: metrics.rowHeight))
            }
        }
        func characters(_ text: String) -> [(key: KeyboardKey, width: CGFloat?)] { text.map { (.character(String($0)), unit) } }

        let (first, middle, last, side, other): (String, String, String, KeyboardKey, KeyboardFace) = switch face {
        case .letters: ("qwertyuiop", "asdfghjkl", "zxcvbnm,.", .shift, .numbers)
        case .numbers: ("1234567890", "@#$&*()'\"", "%-+=/;:,.", .face(.symbols), .letters)
        case .symbols: ("1234567890", "€£¥_^[]{}", "§|~…\\<>!?", .face(.numbers), .letters)
        }
        let globe: [(key: KeyboardKey, width: CGFloat?)] = hasGlobe ? [(.globe, unit)] : []
        return [
            row(0, characters(first) + [(.delete, nil)]),
            row(1, startingAt: (unit + gap) / 2, characters(middle) + [(.ret, nil)]),
            row(2, [(side, unit)] + characters(last) + [(side, nil)]),
            row(3, [(.face(other), unit * 1.25)] + globe + [(.emoji, unit), (.space, nil), (.face(other), unit * 1.25), (.hide, unit)]),
        ]
    }
}
