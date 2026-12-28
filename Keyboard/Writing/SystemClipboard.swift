import UIKit

/// The iPad's clipboard. It is read away from the keys, because iOS may ask the user first, and
/// then the answer takes as long as they do.
enum SystemClipboard {
    /// Goes up with everything that is copied, in any app. iOS tells this without asking anybody.
    static func count() async -> Int {
        await Task.detached { UIPasteboard.general.changeCount }.value
    }

    /// The text on it, and whether iOS gave it without asking: nobody taps "Allow" that fast.
    static func read() async -> (text: String?, wasFree: Bool) {
        await Task.detached {
            let started = Date.now
            let text = UIPasteboard.general.hasStrings ? UIPasteboard.general.string : nil
            return (text, Date.now.timeIntervalSince(started) < 0.25)
        }.value
    }

    /// Puts a text on it, and tells its new count.
    static func write(_ text: String) async -> Int {
        await Task.detached {
            UIPasteboard.general.string = text
            return UIPasteboard.general.changeCount
        }.value
    }
}
