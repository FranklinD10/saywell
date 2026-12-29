import AVFAudio
import DictationCore
import Foundation

/// Google's engine for speech, for people who turned it on. It gets the whole recording once the
/// speaker is done, and needs the same key as Gemini.
enum OnlineSpeech {
    /// The user turned it on.
    static var isOn: Bool {
        get { DictateLink.defaults.bool(forKey: "onlineSpeech") }
        set { DictateLink.defaults.set(newValue, forKey: "onlineSpeech") }
    }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.waitsForConnectivity = false
        return URLSession(configuration: configuration)
    }()

    /// Opens the line to Google while somebody is still talking. Sends nothing they said.
    @concurrent static func connect() async {
        guard let key = GeminiKey.read(), let request = try? Gemini.greeting(key: key, model: Gemini.hearingModel) else { return }
        _ = try? await session.data(for: request)
    }

    /// `samples` come at 16,000 a second.
    @concurrent static func transcribe(_ samples: [Int16]) async throws -> String {
        guard let key = GeminiKey.read() else { throw Gemini.Problem.badKey }
        let sound = WaveFile.data(samples: samples, sampleRate: 16_000)
        let words = DictateLink.place.readDictionary()?.entries.map(\.term) ?? []
        do {
            return try await send(Gemini.hearing(key: key, sound: sound, words: words))
        } catch Gemini.Problem.server(400) {
            return try await send(Gemini.hearing(key: key, sound: sound, words: words, isPlain: true))
        }
    }

    @concurrent static func transcribe(fileAt url: URL) async throws -> String {
        try await transcribe(OpenSpeech.samples(of: url).map { Int16(max(-1, min(1, $0)) * 32_767) })
    }

    private static func send(_ request: URLRequest) async throws -> String {
        let (data, response) = try await session.data(for: request)
        return try Gemini.readHeard(data, status: (response as? HTTPURLResponse)?.statusCode ?? 0)
    }
}
