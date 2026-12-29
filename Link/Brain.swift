import DictationCore
import Foundation
import Security

/// Which AI tidies and rewrites the words: Apple's on the device, or Gemini online if the user
/// picked it and gave it a key. Compiled into the app, which sets it, and the keyboard.
enum Brain: String, CaseIterable {
    case apple, gemini

    nonisolated(unsafe) private static let shared = DictateLink.defaults

    static var choice: Brain {
        get { shared.string(forKey: "brain").flatMap(Brain.init) ?? .apple }
        set { shared.set(newValue.rawValue, forKey: "brain") }
    }

    static var geminiModel: String {
        get { Gemini.tidyModel(shared.string(forKey: "geminiModel") ?? "") }
        set { shared.set(newValue, forKey: "geminiModel") }
    }

    /// Lists and line breaks are typed as one line everywhere, not only in games.
    static var alwaysOneLine: Bool {
        get { shared.bool(forKey: "alwaysOneLine") }
        set { shared.set(newValue, forKey: "alwaysOneLine") }
    }

    /// Whether a message is written in the box inside the keyboard, and only goes into the app when
    /// it is ready. In games that is the only place where it can be corrected.
    /// Google's own list of models, as it was the last time it could be read.
    static var geminiModels: [Gemini.Model] {
        get { shared.data(forKey: "geminiModels").flatMap { try? JSONDecoder().decode([Gemini.Model].self, from: $0) } ?? [] }
        set { shared.set(try? JSONEncoder().encode(newValue), forKey: "geminiModels") }
    }

    /// Reads that list again. nil without a key or without internet.
    static func readGeminiModels() async -> [Gemini.Model]? {
        guard let key = GeminiKey.read(), let request = try? Gemini.models(key: key),
            let (data, answer) = try? await URLSession.shared.data(for: request),
            let models = try? Gemini.readModels(data, status: (answer as? HTTPURLResponse)?.statusCode ?? 0), !models.isEmpty
        else { return nil }
        geminiModels = models
        return models
    }

    static func writesFirst(inGame: Bool) -> Bool {
        if let chosen = shared.object(forKey: writesFirstKey(inGame: inGame)) as? Bool { return chosen }
        // Up to version 0.5 the setting "See the text first" could be on everywhere.
        return inGame || shared.string(forKey: "showsFirst") == "always"
    }

    static func setWritesFirst(_ on: Bool, inGame: Bool) { shared.set(on, forKey: writesFirstKey(inGame: inGame)) }

    private static func writesFirstKey(inGame: Bool) -> String { inGame ? "writesFirstInGames" : "writesFirstElsewhere" }

    /// The app records for the keyboard, so that a game's sound goes on.
    static var recordsFromApp: Bool {
        get { shared.bool(forKey: "recordsFromApp") }
        set { shared.set(newValue, forKey: "recordsFromApp") }
    }

    /// Gemini, ready to be asked. nil unless the user turned it on and there is a key. `note` goes
    /// with the text: see `VoiceMemory.note`.
    static func geminiClient(notes: AskNotes = AskNotes()) -> GeminiClient? {
        guard choice == .gemini, let key = GeminiKey.read() else { return nil }
        return GeminiClient(key: key, model: geminiModel, notes: notes)
    }

    static func message(for error: any Error) -> String {
        if let problem = error as? Gemini.Problem { return problem.message }
        switch (error as? URLError)?.code {
        case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed: return "No internet for Gemini."
        case .timedOut: return "Gemini took too long."
        default: return "Couldn't reach Gemini."
        }
    }
}

/// The user's Gemini key, kept in the device's keychain and nowhere else. The keychain is
/// shared between the app and its keyboard through their common group.
enum GeminiKey {
    private static var place: [CFString: Any] {
        var place: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword, kSecAttrService: "saywell", kSecAttrAccount: "gemini",
        ]
        if DictateLink.link != nil { place[kSecAttrAccessGroup] = DictateLink.group }
        return place
    }

    static func read() -> String? {
        var query = place
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var found: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess, let data = found as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Saves the key, or forgets it when given nil. False when the device refused.
    @discardableResult
    static func save(_ key: String?) -> Bool {
        let removed = SecItemDelete(place as CFDictionary)
        guard let key else { return removed == errSecSuccess || removed == errSecItemNotFound }
        var item = place
        item[kSecValueData] = Data(key.utf8)
        // Never copied to a backup or to another device.
        item[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }
}

/// Asks Gemini to change a text. Nothing is kept on the device.
final class GeminiClient: Cleaner {
    let name = "gemini"
    private let key: String
    private let model: String
    private let notes: AskNotes

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 7
        configuration.waitsForConnectivity = false
        return URLSession(configuration: configuration)
    }()

    init(key: String, model: String, notes: AskNotes = AskNotes()) {
        self.key = key
        self.model = model
        self.notes = notes
    }

    /// Opens the line to Google while the speaker is still talking. Sends nothing they said.
    func connect() {
        guard let request = try? Gemini.greeting(key: key, model: model) else { return }
        Self.session.dataTask(with: request).resume()
    }

    func clean(_ raw: String, onPartial: @escaping @Sendable (String) -> Void) async throws -> String {
        try await ask(CleanupPrompt.instructionsWithExamples(for: .message), CleanupPrompt.user(raw, note: notes.note, before: notes.before(raw, forGemini: true)))
    }

    func rewrite(_ text: String, style: Rewrite.Style) async throws -> String {
        try await ask(Rewrite.instructions(for: style), Rewrite.user(text, note: notes.note, before: notes.before(text, forGemini: true)))
    }

    private func ask(_ instructions: String, _ text: String) async throws -> String {
        do {
            return try await ask(model, instructions, text)
        } catch let problem as Gemini.Problem where model != Gemini.quickModel && problem.isAboutTheModel {
            return try await ask(Gemini.quickModel, instructions, text)
        }
    }

    private func ask(_ model: String, _ instructions: String, _ text: String) async throws -> String {
        let request = try Gemini.request(key: key, model: model, instructions: instructions, text: text)
        let (data, response) = try await Self.session.data(for: request)
        return try Gemini.read(data, status: (response as? HTTPURLResponse)?.statusCode ?? 0)
    }
}
