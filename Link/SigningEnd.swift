import DictationCore
import Foundation

/// When this copy of Saywell stops opening. The app and the keyboard each carry a profile of their own.
enum SigningEnd {
    /// nil for a copy that doesn't run out.
    static var date: Date? {
        #if DEBUG
            // Asked each time: iOS keeps the keyboard's process from one test to the next.
            let isKeyboard = Bundle.main.bundlePath.hasSuffix(".appex")
            let hours = (isKeyboard ? DictateLink.defaults : .standard).double(forKey: "endsIn")
            if hours > 0 { return .now + hours * 3600 }
        #endif
        return ofProfile
    }

    private static let ofProfile = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision")
        .flatMap { try? Data(contentsOf: $0) }.flatMap(Renewal.end)

    static var isSoon: Bool { date.map { Renewal.isSoon($0, now: .now) } ?? false }

    static func short(_ date: Date) -> String { date.formatted(.dateTime.weekday(.abbreviated).hour().minute()) }
    static func long(_ date: Date) -> String { date.formatted(.dateTime.weekday(.wide).day().month(.wide).hour().minute()) }
}
