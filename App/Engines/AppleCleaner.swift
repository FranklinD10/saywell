import DictationCore
import FoundationModels
import Synchronization

/// Cleanup with the model built into iOS. On-device only: this never uses Private Cloud Compute.
final class AppleCleaner: Cleaner {
    let name = "apple"
    private let note: String?

    init(note: String? = nil) { self.note = note }

    /// Set to change what people wrote without judging it. The usual setting refuses ordinary
    /// chat from games, such as talk of a robbery or a fight.
    static let model = SystemLanguageModel(guardrails: .permissiveContentTransformations)
    static var isAvailable: Bool { model.isAvailable }
    /// The message wording was tuned for this model on real transcripts.
    static let instructions = CleanupPrompt.instructionsWithExamples(for: .message)

    func clean(_ raw: String, onPartial: @escaping @Sendable (String) -> Void) async throws -> String {
        guard Self.isAvailable else { throw CleanerError.unavailable }
        let session = ReadySession.take(Self.instructions)
        let options = GenerationOptions.steady(maxTokens: TokenBudget.maxOutputTokens(for: raw))
        var latest = ""
        for try await snapshot in session.streamResponse(to: CleanupPrompt.user(raw, note: note), options: options) {
            latest = snapshot.content
            onPartial(latest)
        }
        return latest
    }
}

/// A session with Apple's model, made ready while the speaker is still talking. Loading the model
/// and reading the instructions is most of the wait for a short message.
enum ReadySession {
    private struct Waiting {
        let instructions: String
        let session: LanguageModelSession
    }
    private static let waiting = Mutex<Waiting?>(nil)

    static func prepare(_ instructions: String) {
        guard AppleCleaner.isAvailable, waiting.withLock({ $0?.instructions }) != instructions else { return }
        let session = LanguageModelSession(model: AppleCleaner.model, instructions: instructions)
        session.prewarm()
        let ready = Waiting(instructions: instructions, session: session)
        waiting.withLock { $0 = ready }
    }

    /// Each session answers once, so that nothing from an earlier message carries over.
    static func take(_ instructions: String) -> LanguageModelSession {
        let ready = waiting.withLock { held in
            defer { held = nil }
            return held
        }
        if let ready, ready.instructions == instructions { return ready.session }
        return LanguageModelSession(model: AppleCleaner.model, instructions: instructions)
    }
}

extension GenerationOptions {
    /// The likeliest words each time, so the same text always comes out the same way.
    static func steady(maxTokens: Int) -> GenerationOptions {
        #if compiler(>=6.4)
            GenerationOptions(samplingMode: .greedy, maximumResponseTokens: maxTokens)
        #else
            // Xcode 26's name for it. The simulator tests are built with that one.
            GenerationOptions(sampling: .greedy, maximumResponseTokens: maxTokens)
        #endif
    }
}
