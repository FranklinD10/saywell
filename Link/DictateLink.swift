import DictationCore
import Foundation

/// Where the app and the keyboard meet: a shared folder for the files, and system-wide
/// notifications to say "look again". Compiled into both.
enum DictateLink {
    /// The app group shared by the app and the keyboard. The build names it in the
    /// `DictateAppGroup` Info.plist key; whoever signs the app for the device may rename it.
    static let group: String = {
        let info = Bundle.main.infoDictionary ?? [:]
        let profile = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision")
            .flatMap { try? Data(contentsOf: $0) }
        return AppGroup.pick(
            base: info["DictateAppGroup"] as? String ?? "group.io.github.franklind10.saywell",
            listed: info["ALTAppGroups"] as? [String] ?? [],
            granted: profile.map { AppGroup.granted(byProfile: $0) } ?? [],
            isUsable: { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0) != nil })
    }()
    static let stateChanged = "\(group).link.state"
    static let commandSent = "\(group).link.command"
    /// Opens the app and turns listening on.
    static let listenURL = URL(string: "saywell://listen")!

    /// nil when the shared folder is unavailable: in the keyboard, that means Full Access is off.
    static var link: KeyboardLink? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group).map {
            KeyboardLink(directory: $0.appendingPathComponent("link", isDirectory: true))
        }
    }

    /// Settings the app and the keyboard both read. Without a shared folder, each keeps its own.
    static var defaults: UserDefaults {
        link == nil ? .standard : UserDefaults(suiteName: group) ?? .standard
    }

    static func post(_ name: String) {
        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDarwinNotifyCenter(), CFNotificationName(name as CFString), nil, nil, true)
    }
}

/// Listens for one cross-process notification for as long as it is kept alive.
final class DarwinObserver: @unchecked Sendable {
    private let handler: @Sendable () -> Void
    private let name: String

    init(_ name: String, handler: @escaping @Sendable () -> Void) {
        self.name = name
        self.handler = handler
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(), Unmanaged.passUnretained(self).toOpaque(),
            { _, observer, _, _, _ in
                guard let observer else { return }
                Unmanaged<DarwinObserver>.fromOpaque(observer).takeUnretainedValue().handler()
            }, name as CFString, nil, .deliverImmediately)
    }

    deinit {
        CFNotificationCenterRemoveObserver(
            CFNotificationCenterGetDarwinNotifyCenter(), Unmanaged.passUnretained(self).toOpaque(),
            CFNotificationName(name as CFString), nil)
    }
}
