import DictationCore
import Foundation
import Speech

/// One way this device can turn speech into text. The voice test in the app finds out which one
/// understands its user best, and from then on the keyboard and the app both use that one.
enum SpeechEngine: Hashable, Sendable {
    /// Apple's newest engine, for one kind of English. A quick one shows the words sooner and is
    /// a little less careful.
    case apple(String, isQuick: Bool)
    /// The engine behind Apple's own dictation, told to expect a strong accent.
    case accent(String)
    /// Cohere's open engine, once the app has downloaded it. Apple's quick one shows the words
    /// meanwhile.
    case cohere
    /// Google's engine, online, for people who turned it on.
    case online

    /// The careful one. It shows the words a moment later than the quick one, and gets more of them right.
    static let standard = SpeechEngine.apple("en-US", isQuick: false)

    /// The one in use.
    static var current: SpeechEngine {
        get {
            let picked = DictateLink.defaults.string(forKey: "speechEngine").flatMap(SpeechEngine.init) ?? standard
            // The quick one was the first choice before 0.8.
            if case .apple(let english, isQuick: true) = picked { return .apple(english, isQuick: false) }
            return picked
        }
        set { DictateLink.defaults.set(newValue.id, forKey: "speechEngine") }
    }

    var id: String {
        switch self {
        case .apple(let english, let isQuick): isQuick ? "quick:\(english)" : "apple:\(english)"
        case .accent(let english): "accent:\(english)"
        case .cohere: "open:cohere-nano"
        case .online: "online:gemini"
        }
    }

    /// Reads the whole recording once it is over. Apple's quick one shows the words meanwhile, and
    /// they are typed when this one fails.
    var readsAfterwards: Bool { self == .cohere || self == .online }

    init?(id: String) {
        let parts = id.split(separator: ":").map(String.init)
        guard parts.count == 2 else { return nil }
        switch parts[0] {
        case "quick": self = .apple(parts[1], isQuick: true)
        case "apple": self = .apple(parts[1], isQuick: false)
        case "accent": self = .accent(parts[1])
        case "open": self = .cohere
        case "online": self = .online
        default: return nil
        }
    }

    var title: String {
        switch self {
        case .apple(let english, let isQuick): "Apple, " + (isQuick ? "quick " : "") + Self.name(of: english)
        case .accent(let english): "Apple for strong accents, " + Self.name(of: english)
        case .cohere: "Cohere"
        case .online: "Gemini, online"
        }
    }

    private static func name(of english: String) -> String {
        switch english {
        case "en-US": "American"
        case "en-GB": "British"
        case "en-ZA": "South African"
        case "en-IN": "Indian"
        default: Locale(identifier: "en-US").localizedString(forIdentifier: english) ?? english
        }
    }

    /// The kinds of English worth trying. Apple has none for West Africa.
    private static let englishes = ["en-US", "en-GB", "en-ZA", "en-IN"]

    /// Everything this device could run, the one Saywell starts out with first.
    static func available() async -> [SpeechEngine] {
        func has(_ english: String, in locales: [Locale]) -> Bool { locales.contains { $0.identifier(.bcp47) == english } }
        var engines: [SpeechEngine] = []
        if SpeechTranscriber.isAvailable {
            let locales = await SpeechTranscriber.supportedLocales
            engines.append(standard)
            engines += englishes.filter { has($0, in: locales) }.map { SpeechEngine.apple($0, isQuick: false) }.filter { $0 != standard }
        }
        let locales = await DictationTranscriber.supportedLocales
        engines += englishes.filter { has($0, in: locales) }.map { SpeechEngine.accent($0) }
        if OpenSpeech.isInstalled { engines.append(.cohere) }
        if OnlineSpeech.isOn, GeminiKey.read() != nil { engines.append(.online) }
        return engines
    }

    /// Whether the device already holds what this engine needs.
    func isReady() async -> Bool {
        let installed: [Locale]
        switch self {
        case .apple:
            guard SpeechTranscriber.isAvailable else { return false }
            installed = await SpeechTranscriber.installedLocales
        case .accent:
            installed = await DictationTranscriber.installedLocales
        case .cohere:
            return OpenSpeech.isInstalled
        case .online:
            return true
        }
        return installed.contains { $0.identifier(.bcp47) == english }
    }

    /// Apple's part that does the work, and how to hear from it.
    struct Listener: Sendable {
        let module: any SpeechModule
        /// Hands over each piece of text, and whether it is final, until the sound ends.
        let listen: @Sendable (_ report: @escaping @Sendable (String, Bool) async -> Void) async throws -> Void
    }

    /// `isLive` gives words while they are spoken. A new one is needed for every recording. The
    /// open engine is none of Apple's parts, so its place is taken by the one Saywell starts out with.
    func listener(isLive: Bool) -> Listener {
        switch self {
        case .apple(let english, let isQuick):
            // Quick results: without them the first live words take about four seconds to appear.
            var options: Set<SpeechTranscriber.ReportingOption> = isLive || isQuick ? [.volatileResults] : []
            if isQuick { options.insert(.fastResults) }
            let transcriber = SpeechTranscriber(
                locale: Locale(identifier: english), transcriptionOptions: [], reportingOptions: options, attributeOptions: [])
            return Listener(module: transcriber) { report in
                for try await result in transcriber.results { await report(String(result.text.characters), result.isFinal) }
            }
        case .accent(let english):
            let transcriber = DictationTranscriber(
                locale: Locale(identifier: english), contentHints: [.shortForm, .atypicalSpeech],
                transcriptionOptions: [.punctuation], reportingOptions: isLive ? [.volatileResults] : [], attributeOptions: [])
            return Listener(module: transcriber) { report in
                for try await result in transcriber.results { await report(String(result.text.characters), result.isFinal) }
            }
        case .cohere, .online:
            return Self.standard.listener(isLive: isLive)
        }
    }

    /// Makes sure Apple's speech model for this engine is on the device, and hands back the
    /// listener. Where that can't be done, the engine Saywell starts out with takes over.
    func ready(isLive: Bool) async throws -> Listener {
        do {
            let listener = listener(isLive: isLive)
            try await Self.install(listener)
            return listener
        } catch {
            guard self != .standard else { throw error }
            let listener = Self.standard.listener(isLive: isLive)
            try await Self.install(listener)
            return listener
        }
    }

    /// Lets iOS clear away the speech models of the engines that lost.
    static func letGo(except kept: [SpeechEngine]) async {
        let needed = Set(kept.map(\.english))
        for locale in await AssetInventory.reservedLocales where !needed.contains(locale.identifier(.bcp47)) {
            await AssetInventory.release(reservedLocale: locale)
        }
    }

    private var english: String {
        switch self {
        case .apple(let english, _), .accent(let english): english
        case .cohere, .online: "en-US"
        }
    }

    static func install(_ listener: Listener) async throws {
        // With the model already there this only reserves it, which takes milliseconds.
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [listener.module]) {
            try await request.downloadAndInstall()
        }
    }
}
