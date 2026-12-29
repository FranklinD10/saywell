import Foundation
import Testing
@testable import DictationCore

/// The tones correct a message. They don't write a new one.
@Suite struct LightTouchTests {
    private let staff = OwnTone(name: "Admin", how: "Polite and calm.")

    @Test(arguments: [
        ("send me your id", "Admin: Please send me your ID.", "Please send me your ID."),
        ("send me your id", "**Admin:** please send me your ID.", "Please send me your ID."),
        ("send me your id", "Formal message: Send me your ID.", "Send me your ID."),
        ("send me your id", "Please note: send me your ID.", "Please note: send me your ID."),
        ("admin send me your id", "Admin: send me your ID.", "Admin: send me your ID."),
    ])
    func aLabelInFrontGoes(said: String, answer: String, wanted: String) {
        #expect(Rewrite.withoutLabel(answer, original: said, tone: staff) == wanted)
    }

    @Test func aToneIsNeverNamedInTheText() {
        #expect(Rewrite.acceptTone(original: "send me your id", rewritten: "Admin: Send me your ID.", style: .own(staff)) == "Send me your ID.")
        #expect(!Rewrite.instructions(for: .own(staff)).contains("Admin"))
    }

    @Test func aNewMessageIsNotACorrection() {
        let said = "i checked your video and the player shot you near the bank before the robbery started so i will take care of it"
        #expect(Rewrite.acceptTone(
            original: said, rewritten: "I checked your video, and the player shot you near the bank before the robbery started, so I will take care of it.",
            style: .formal) != nil)
        #expect(Rewrite.acceptTone(
            original: said, rewritten: "Your complaint has been reviewed thoroughly, and appropriate measures will follow against the offender shortly.",
            style: .formal) == nil)
        // A greeting that nobody said, and other words for the same thing.
        #expect(Rewrite.acceptTone(
            original: "yo boss the car is ready you can come pick it up", rewritten: "Good evening, the car is ready. You may come and collect it.",
            style: .formal) == nil)
        #expect(Rewrite.accept(original: "ill be late", rewritten: "Rewritten: I will be late.", style: .formal) == "I will be late.")
    }

    @Test func aMisheardWordMayBePutRight() {
        #expect(CleanupGuard.check(raw: "please weight for me at the gate", cleaned: "Please wait for me at the gate.", level: .strict) == .accept)
        #expect(CleanupGuard.check(raw: "please wait for me at the gate", cleaned: "Please stay for me at the gate.", level: .strict) != .accept)
        #expect(CleanupGuard.check(raw: "send him the money", cleaned: "Send her the honey.", level: .strict) != .accept || SoundAlike.score("money", "honey") >= 0.8)
    }
}

@Suite struct GeminiSpeechTests {
    private func body(_ request: URLRequest) throws -> [String: Any] {
        try #require(try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any])
    }

    @Test func aRecordingGoesOutWithItsWords() throws {
        let sound = WaveFile.data(samples: [1, 2, 3], sampleRate: 16_000)
        let request = try Gemini.hearing(key: "secret", sound: sound, words: ["Saywell", ""])
        #expect(request.url?.absoluteString == "https://generativelanguage.googleapis.com/v1beta/interactions")
        #expect(request.value(forHTTPHeaderField: "x-goog-api-key") == "secret")
        let sent = try body(request)
        #expect(sent["model"] as? String == "gemini-transcribe-1" && sent["store"] as? Bool == false)
        let input = try #require((sent["input"] as? [[String: Any]])?.first)
        #expect(input["type"] as? String == "audio" && input["mime_type"] as? String == "audio/wav")
        #expect(input["data"] as? String == sound.base64EncodedString())
        let hearing = (sent["generation_config"] as? [String: Any])?["transcription_config"] as? [String: Any]
        #expect(hearing?["custom_vocabulary"] as? [String] == ["Saywell"] && hearing?["language_codes"] as? [String] == ["en-US"])
        #expect(try body(Gemini.hearing(key: "secret", sound: sound, words: [], isPlain: true)).keys.sorted() == ["input", "model"])
    }

    @Test func theAnswerIsRead() throws {
        let answer = #"{"id":"a","status":"completed","steps":[{"type":"user_input","content":[{"type":"audio"}]},{"type":"thought","signature":"x"},{"type":"model_output","content":[{"type":"text","text":"Hello world. ","annotations":[]},{"type":"text","text":"Bye."}]}]}"#
        #expect(try Gemini.readHeard(Data(answer.utf8), status: 200) == "Hello world. Bye.")
        #expect(try Gemini.readHeard(Data(#"{"output_text":" Hi "}"#.utf8), status: 200) == "Hi")
        #expect(throws: Gemini.Problem.noAnswer) { try Gemini.readHeard(Data(#"{"steps":[]}"#.utf8), status: 200) }
        #expect(throws: Gemini.Problem.limitReached) { try Gemini.readHeard(Data(), status: 429) }
    }

    @Test func theSmartModelThinksALittle() throws {
        func level(_ model: String) throws -> String? {
            let sent = try body(Gemini.request(key: "k", model: model, instructions: "a", text: "b"))
            return ((sent["generationConfig"] as? [String: Any])?["thinkingConfig"] as? [String: Any])?["thinkingLevel"] as? String
        }
        #expect(try level(Gemini.defaultModel) == "low")
        #expect(try level(Gemini.quickModel) == nil && level("gemini-2.5-flash") == nil)
        #expect(Gemini.Problem.limitReached.isAboutTheModel && !Gemini.Problem.badKey.isAboutTheModel)
    }
}
