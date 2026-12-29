import Foundation
import Testing

@testable import DictationCore

@Suite struct GeminiModelsTests {
    @Test func onlyTheOnesThatWrite() throws {
        func entry(_ name: String, _ title: String, _ method: String = "generateContent") -> String {
            #"{"name":"models/\#(name)","displayName":"\#(title)","supportedGenerationMethods":["\#(method)","countTokens"]}"#
        }
        let list = [
            entry("gemini-2.5-flash", "Gemini 2.5 Flash"), entry("gemini-3.8-flash", "Gemini 3.8 Flash"), entry("gemini-3.8-flash-001", "Gemini 3.8 Flash 001"),
            entry("gemini-flash-latest", "Gemini Flash Latest"), entry("gemini-3.8-flash-image", "Pictures"), entry("gemini-3.8-flash-tts", "Voice"),
            entry("gemini-embedding-2", "Embedding", "embedContent"), entry("gemma-4", "Gemma 4"), entry("gemini-3.5-flash-lite", "Gemini 3.5 Flash-Lite"),
        ].joined(separator: ",")
        let models = try Gemini.readModels(Data("{\"models\":[\(list)]}".utf8), status: 200)
        #expect(models.map(\.id) == ["gemini-flash-latest", "gemini-3.8-flash", "gemini-3.5-flash-lite", "gemini-2.5-flash"])
        #expect(models[1].name == "Gemini 3.8 Flash")
        #expect(throws: (any Error).self) { try Gemini.readModels(Data("{}".utf8), status: 403) }
        #expect(try Gemini.models(key: "k").value(forHTTPHeaderField: "x-goog-api-key") == "k")
    }
}
