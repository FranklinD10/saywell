import Foundation

/// Google's Gemini, for people who would rather use it than the model on the device. This is
/// only what to send and how to read the answer; the app and the keyboard do the sending.
public enum Gemini {
    public static let defaultModel = "gemini-3.5-flash-lite"

    public enum Problem: Error, Sendable, Equatable {
        case badKey, limitReached, unknownModel, declined, noAnswer
        case server(Int)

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
                contents: [Content(role: "user", parts: [Part(text: text)])]))
        return request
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
        switch status {
        case 200: break
        // A wrong key comes back as a plain "bad request" that names the key.
        case 400: throw String(decoding: data, as: UTF8.self).contains("API_KEY_INVALID") ? Problem.badKey : .server(400)
        case 401, 403: throw Problem.badKey
        case 404: throw Problem.unknownModel
        case 429: throw Problem.limitReached
        default: throw Problem.server(status)
        }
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
}
