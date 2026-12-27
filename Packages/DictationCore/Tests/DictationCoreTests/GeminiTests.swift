import Foundation
import Testing
@testable import DictationCore

@Suite struct GeminiTests {
    private let key = "TEST-key_0123456789abcdef"

    @Test func theRequestCarriesTheKeyInAHeaderOnly() throws {
        let request = try Gemini.request(key: key, model: "gemini-3.5-flash-lite", instructions: "Be brief.", text: "hi \"there\"")
        let address = try #require(request.url?.absoluteString)
        #expect(address == "https://generativelanguage.googleapis.com/v1beta/models/gemini-3.5-flash-lite:generateContent")
        #expect(!address.contains(key))
        #expect(request.value(forHTTPHeaderField: "x-goog-api-key") == key)
        #expect(request.httpMethod == "POST")
        let sent = try #require(request.httpBody)
        let body = try #require(try JSONSerialization.jsonObject(with: sent) as? [String: Any])
        let system = try #require(body["system_instruction"] as? [String: [[String: String]]])
        #expect(system["parts"]?.first?["text"] == "Be brief.")
        let contents = try #require(body["contents"] as? [[String: Any]])
        #expect(contents.first?["role"] as? String == "user")
        #expect((contents.first?["parts"] as? [[String: String]])?.first?["text"] == "hi \"there\"")
    }

    @Test func pastedKeysAreTidied() {
        #expect(Gemini.tidyKey("  \(key)\n") == key)
        #expect(Gemini.tidyKey("short") == nil)
        #expect(Gemini.tidyKey("this is a sentence, not a key at all") == nil)
    }

    @Test func modelNamesCannotChangeTheAddress() {
        #expect(Gemini.tidyModel(" models/gemini-3.6-flash ") == "gemini-3.6-flash")
        #expect(Gemini.tidyModel("") == Gemini.defaultModel)
        #expect(Gemini.tidyModel("../../evil?x=1") == Gemini.defaultModel)
    }

    @Test func theAnswerIsRead() throws {
        let data = Data(
            #"{"candidates":[{"content":{"parts":[{"text":"thinking","thought":true},{"text":"Good "},{"text":"evening."}],"role":"model"},"finishReason":"STOP"}]}"#.utf8)
        #expect(try Gemini.read(data, status: 200) == "Good evening.")
    }

    @Test func problemsAreNamed() {
        func problem(_ json: String, _ status: Int) -> Gemini.Problem? {
            do {
                _ = try Gemini.read(Data(json.utf8), status: status)
                return nil
            } catch { return error as? Gemini.Problem }
        }
        #expect(problem(#"{"error":{"code":400,"details":[{"reason":"API_KEY_INVALID"}]}}"#, 400) == .badKey)
        #expect(problem(#"{"error":{"code":400}}"#, 400) == .server(400))
        #expect(problem("{}", 403) == .badKey)
        #expect(problem("{}", 404) == .unknownModel)
        #expect(problem("{}", 429) == .limitReached)
        #expect(problem("oops", 503) == .server(503))
        #expect(problem("oops", 200) == .noAnswer)
        #expect(problem(#"{"promptFeedback":{"blockReason":"SAFETY"}}"#, 200) == .declined)
        #expect(problem(#"{"candidates":[{"finishReason":"SAFETY"}]}"#, 200) == .declined)
        #expect(problem(#"{"candidates":[{"content":{"parts":[{"text":"Half an ans"}]},"finishReason":"MAX_TOKENS"}]}"#, 200) == .noAnswer)
    }
}
