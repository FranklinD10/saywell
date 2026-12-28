#if DEBUG
    import DictationCore
    import Foundation

    /// Stands in for the microphone in the simulator: "hears" a fixed sentence word by word.
    final class ScriptedTranscriber: Transcriber, @unchecked Sendable {
        static let script =
            "um so I was like thinking we could uh move the demo to Thursday because the client is travelling "
            + "and you know we should also bring the updated pricing sheet for get hub"
        private var continuation: AsyncThrowingStream<TranscriptEvent, Error>.Continuation?
        private var feeding: Task<Void, Never>?
        private let lock = NSLock()
        private var heard = ""

        func start(writingAudioTo url: URL) async throws -> AsyncThrowingStream<TranscriptEvent, Error> {
            try? Data().write(to: url)
            let (stream, continuation) = AsyncThrowingStream<TranscriptEvent, Error>.makeStream()
            self.continuation = continuation
            lock.withLock { heard = "" }
            feeding = Task { [weak self] in
                for word in Self.script.split(separator: " ") {
                    try? await Task.sleep(for: .milliseconds(120))
                    guard let self, !Task.isCancelled else { return }
                    let text = self.lock.withLock { () -> String in
                        self.heard += (self.heard.isEmpty ? "" : " ") + word
                        return self.heard
                    }
                    continuation.yield(.partial(text))
                }
            }
            return stream
        }

        func stop() async {
            feeding?.cancel()
            continuation?.yield(.final(lock.withLock { heard }))
            continuation?.finish()
        }

        func transcribe(fileAt url: URL) async throws -> String { Self.script }
    }

    /// Stands in for a model: streams a tidied version of whatever it is given.
    struct ScriptedCleaner: Cleaner {
        let name = "scripted"

        func clean(_ raw: String, onPartial: @escaping @Sendable (String) -> Void) async throws -> String {
            let kept = TextStats.words(raw).filter { !["um", "uh", "like", "so", "you", "know"].contains($0) }
            guard let first = kept.first else { return "" }
            let words = [first.capitalized] + kept.dropFirst()
            var text = ""
            for word in words {
                try await Task.sleep(for: .milliseconds(40))
                text += (text.isEmpty ? "" : " ") + word
                onPartial(text)
            }
            return text + "."
        }
    }
#endif

#if DEBUG
    /// Stands in for the speech engines in the simulator, which has none: the American one mishears
    /// what accents change, and the British one does better.
    @MainActor
    enum ScriptedEars {
        static func voice(_ dictionary: DictionaryModel) -> VoiceModel {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("FakeVoice", isDirectory: true)
            try? FileManager.default.removeItem(at: folder)
            try? DictateLink.place.writeVoice(VoiceMemory(), .app)
            SpeechEngine.current = .standard
            return VoiceModel(
                folder: folder, dictionary: dictionary, ears: hear,
                engines: { [.standard, .apple("en-US", isQuick: false), .apple("en-GB", isQuick: false), .accent("en-US")] })
        }

        private static let hear: VoiceModel.Ears = { _, engine, line in
            try await Task.sleep(for: .milliseconds(15))
            var swaps = [("Sideload", "Start load"), ("formal", "former")]
            if engine != .apple("en-GB", isQuick: false) {
                swaps += [("three", "tree"), ("papers", "peppers"), ("bridge", "breach"), ("phone", "form"), ("price", "prize")]
            }
            if engine == .accent("en-US") { swaps += [("home", "whom"), ("meal", "mill")] }
            return swaps.reduce(line.text) { $0.replacingOccurrences(of: $1.0, with: $1.1) }
        }
    }
#endif
