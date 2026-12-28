import Darwin
import Foundation

/// How long things take on this very iPad: the average of the last few times. The keyboard measures,
/// and the Checks page and the line behind the mic show it.
enum Speed: String, CaseIterable {
    /// From iOS starting the keyboard to keys on the screen.
    case open
    /// From a tap on the mic to the moment it listens.
    case mic
    /// From the checkmark to all the words being heard.
    case hearing
    /// From the checkmark to the finished text.
    case text
    /// From a tap on a tone to the text in that tone.
    case tone

    var title: String {
        switch self {
        case .open: "Keyboard opens"
        case .mic: "Mic starts"
        case .hearing: "Words heard"
        case .text: "Text ready"
        case .tone: "Tone changed"
        }
    }

    private var key: String { "speed-\(rawValue)" }
    private var last: [Double] { DictateLink.defaults.array(forKey: key) as? [Double] ?? [] }

    static func note(_ what: Speed, since start: Date?) {
        guard let start else { return }
        let seconds = Date.now.timeIntervalSince(start)
        // Longer than that, the iPad slept in between.
        guard (0..<60).contains(seconds) else { return }
        DictateLink.defaults.set(Array((what.last + [seconds]).suffix(10)), forKey: what.key)
    }

    var average: Double? { last.isEmpty ? nil : last.reduce(0, +) / Double(last.count) }

    /// "0.42 s", or nil before the first time.
    var shown: String? { average.map { String(format: $0 < 1 ? "%.2f s" : "%.1f s", $0) } }

    /// When iOS started this process.
    static let processStart: Date = {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var name: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&name, 4, &info, &size, nil, 0) == 0 else { return .now }
        let time = info.kp_proc.p_starttime
        return Date(timeIntervalSince1970: Double(time.tv_sec) + Double(time.tv_usec) / 1_000_000)
    }()
}
