import Foundation

/// Rules for the open speech engine, which reads a recording once it is over, while Apple's shows
/// the words as they are spoken.
public enum SecondEar {
    /// Whether a keyboard has the memory for it, in megabytes. iOS closes a keyboard that takes
    /// more than it allows, and how much that is differs between devices.
    public static func fitsKeyboard(used: Double, left: Double) -> Bool { left >= 60 && used + left >= 115 }

    /// What to type: what the careful engine read, unless it doesn't look like the same recording.
    /// Such engines make text up when there was nothing to hear, and can go round in circles.
    public static func pick(_ careful: String?, over live: String) -> String {
        let careful = careful?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let (read, heard) = (count(careful), count(live))
        guard heard > 0, read > 0, read <= heard * 2 + 6, read * 3 + 3 >= heard else { return live }
        return careful
    }

    /// How long to wait for it once the speaker is done, in seconds.
    public static func patience(for seconds: Double) -> Double { min(8, 2.5 + max(0, seconds) / 12) }

    /// The same for the online engine, which has to get the recording first.
    public static func onlinePatience(for seconds: Double) -> Double { min(14, 5 + max(0, seconds) / 8) }

    private static func count(_ text: String) -> Int { text.split(whereSeparator: \.isWhitespace).count }
}
