import Foundation

/// Google's Gemini, for people who would rather use it than the model on the device. This is
/// only what to send and how to read the answer; the app and the keyboard do the sending.
public enum Gemini {
    /// Thinks for a moment, and is still quick.
    public static let defaultModel = "gemini-3.8-flash"
    /// Answers at once, and takes over when the other one can't.
    public static let quickModel = "gemini-3.5-flash-lite"
    /// Turns a recording into text.
    public static let hearingModel = "gemini-transcribe-1"

    public enum Problem: Error, Sendable, Equatable {
        case badKey, limitReached, unknownModel, declined, noAnswer
        case server(Int)

        /// Another model may still answer: each has a free limit of its own.
        public var isAboutTheModel: Bool {
            switch self {
            case .limitReached, .unknownModel: true
            case .server(let code): code >= 500
            default: false
            }
        }

        public var message: String {
            switch self {
            case .badKey: "Google didn't accept that key."
            case .limitReached: "You've reached Gemini's free limit for now."
            case .unknownModel: "Google doesn't have a model with that name."
            case .declined: "Gemini declined to rewrite that."
            case .noAnswer: "Gemini sent back no text."
            case .server(let code): "Gemini had a problem (\(code))."
            }
        }
    }

    /// A key as it can be sent: pasted keys often bring a space or a line break along.
    public static func tidyKey(_ pasted: String) -> String? {
        let key = pasted.trimmingCharacters(in: .whitespacesAndNewlines)
        guard key.count >= 20, key.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "-_.".contains($0)) })
        else { return nil }
        return key
    }

    /// A model name that is safe to put in an address, or the usual one.
    public static func tidyModel(_ typed: String) -> String {
        var name = typed.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if name.hasPrefix("models/") { name.removeFirst("models/".count) }
        let fits = !name.isEmpty && name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "-.".contains($0)) }
        return fits ? name : defaultModel
    }

    private struct Part: Codable {
        var text: String?
        var thought: Bool?
    }
    private struct Content: Codable {
        var role: String?
        var parts: [Part]?
    }
    private struct Question: Encodable {
        let system_instruction: Content
        let contents: [Content]
        let generationConfig: Settings?
    }
    private struct Settings: Encodable {
        struct Thinking: Encodable { let thinkingLevel: String }
        let thinkingConfig: Thinking
    }
    /// As little thinking as the model allows: a short message needs no more. nil for one that sets it
    /// some other way, or hardly thinks by itself.
    private static func settings(for model: String) -> Settings? {
        model.hasPrefix("gemini-3") && !model.contains("lite") ? Settings(thinkingConfig: .init(thinkingLevel: "low")) : nil
    }
    private struct Answer: Decodable {
        struct Candidate: Decodable {
            var content: Content?
            var finishReason: String?
        }
        struct Feedback: Decodable { var blockReason: String? }
        var candidates: [Candidate]?
        var promptFeedback: Feedback?
    }

    public static func request(key: String, model: String, instructions: String, text: String) throws -> URLRequest {
        let address = "https://generativelanguage.googleapis.com/v1beta/models/\(tidyModel(model)):generateContent"
        guard let url = URL(string: address) else { throw Problem.unknownModel }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // In a header, not in the address, so that the key stays out of logs.
        request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        request.httpBody = try JSONEncoder().encode(
            Question(
                system_instruction: Content(parts: [Part(text: instructions)]),
                contents: [Content(role: "user", parts: [Part(text: text)])], generationConfig: settings(for: tidyModel(model))))
        return request
    }

    /// One of Google's models.
    public struct Model: Codable, Equatable, Identifiable, Sendable {
        public let id: String
        public let name: String
    }

    /// Asks which models there are today.
    public static func models(key: String) throws -> URLRequest {
        guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models?pageSize=1000") else { throw Problem.unknownModel }
        var request = URLRequest(url: url)
        request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        return request
    }

    /// The ones that can tidy a text, the newest first. Google's list also has those for pictures and sound.
    public static func readModels(_ data: Data, status: Int) throws -> [Model] {
        struct Answer: Decodable {
            struct Entry: Decodable {
                let name: String
                let displayName: String?
                let supportedGenerationMethods: [String]?
            }
            let models: [Entry]
        }
        try check(data, status: status)
        let others = ["image", "tts", "audio", "live", "embedding", "transcribe", "vision", "robotics", "computer"]
        // "Latest" always stands for the newest one.
        func version(_ id: String) -> Double {
            id.hasSuffix("latest") ? .infinity : id.split(separator: "-").dropFirst().first.flatMap { Double($0) } ?? 0
        }
        return try JSONDecoder().decode(Answer.self, from: data).models
            .filter { $0.supportedGenerationMethods?.contains("generateContent") == true }
            .map { Model(id: tidyModel($0.name), name: $0.displayName ?? tidyModel($0.name)) }
            .filter { model in
                model.id.hasPrefix("gemini-") && !others.contains { model.id.contains($0) } && model.id.firstMatch(of: /-\d{3}$/) == nil
            }
            .sorted { version($0.id) == version($1.id) ? $0.name < $1.name : version($0.id) > version($1.id) }
    }

    /// Asks only for the model's description, which opens the connection for the real question.
    public static func greeting(key: String, model: String) throws -> URLRequest {
        guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(tidyModel(model))") else {
            throw Problem.unknownModel
        }
        var request = URLRequest(url: url)
        request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        return request
    }

    /// The text Gemini answered with.
    public static func read(_ data: Data, status: Int) throws -> String {
        try check(data, status: status)
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data) else { throw Problem.noAnswer }
        if answer.promptFeedback?.blockReason != nil { throw Problem.declined }
        let first = answer.candidates?.first
        let text = (first?.content?.parts ?? []).filter { $0.thought != true }.compactMap(\.text).joined()
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            let finished = first?.finishReason ?? "STOP"
            throw finished == "STOP" || finished == "MAX_TOKENS" ? Problem.noAnswer : .declined
        }
        // An answer cut off half way must not replace the whole text.
        if first?.finishReason == "MAX_TOKENS" { throw Problem.noAnswer }
        return text
    }

    private static func check(_ data: Data, status: Int) throws {
        switch status {
        case 200: return
        // A wrong key comes back as a plain "bad request" that names the key.
        case 400: throw String(decoding: data, as: UTF8.self).contains("API_KEY_INVALID") ? Problem.badKey : .server(400)
        case 401, 403: throw Problem.badKey
        case 404: throw Problem.unknownModel
        case 429: throw Problem.limitReached
        default: throw Problem.server(status)
        }
    }

    // MARK: Speech

    private struct Recording: Encodable {
        struct Sound: Encodable {
            let type = "audio"
            let data: String
            let mime_type = "audio/wav"
        }
        struct Settings: Encodable {
            struct Hearing: Encodable {
                let language_codes: [String]
                let custom_vocabulary: [String]?
            }
            let transcription_config: Hearing
        }
        let model: String
        let input: [Sound]
        let store: Bool?
        let generation_config: Settings?
    }

    /// Sends a recording, as a WAV file, with the words to expect in it. `isPlain` leaves out everything
    /// that isn't needed, for when Google doesn't accept the full question.
    public static func hearing(key: String, sound: Data, words: [String], isPlain: Bool = false) throws -> URLRequest {
        guard let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/interactions") else { throw Problem.unknownModel }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        let words = Array(words.filter { !$0.isEmpty && $0.count <= 60 }.prefix(500))
        let settings = Recording.Settings(
            transcription_config: .init(language_codes: ["en-US"], custom_vocabulary: words.isEmpty ? nil : words))
        request.httpBody = try JSONEncoder().encode(
            Recording(
                model: hearingModel, input: [.init(data: sound.base64EncodedString())],
                // Google keeps a question for later ones, unless it is told not to.
                store: isPlain ? nil : false, generation_config: isPlain ? nil : settings))
        return request
    }

    private struct Heard: Decodable {
        struct Piece: Decodable { var text: String? }
        struct Step: Decodable {
            var type: String?
            var content: [Piece]
            private enum Keys: String, CodingKey { case type, content }
            init(from decoder: any Decoder) throws {
                let values = try decoder.container(keyedBy: Keys.self)
                type = try? values.decode(String.self, forKey: .type)
                content = (try? values.decode([Piece].self, forKey: .content)) ?? []
            }
        }
        var steps: [Step]?
        var output_text: String?
    }

    /// The words Google heard.
    public static func readHeard(_ data: Data, status: Int) throws -> String {
        try check(data, status: status)
        guard let heard = try? JSONDecoder().decode(Heard.self, from: data) else { throw Problem.noAnswer }
        let pieces = (heard.steps ?? []).filter { $0.type == nil || $0.type == "model_output" }.flatMap(\.content).compactMap(\.text)
        let text = (pieces.isEmpty ? heard.output_text ?? "" : pieces.joined()).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw Problem.noAnswer }
        return text
    }
}
