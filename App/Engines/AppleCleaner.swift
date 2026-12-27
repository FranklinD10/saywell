import DictationCore
import FoundationModels

/// Cleanup with the model built into iOS. On-device only: this never uses Private Cloud Compute.
final class AppleCleaner: Cleaner {
    let name = "apple"

    /// Set to change what people wrote without judging it. The usual setting refuses ordinary
    /// chat from games, such as talk of a robbery or a fight.
    static let model = SystemLanguageModel(guardrails: .permissiveContentTransformations)
    static var isAvailable: Bool { model.isAvailable }

    func clean(_ raw: String, onPartial: @escaping @Sendable (String) -> Void) async throws -> String {
        guard Self.isAvailable else { throw CleanerError.unavailable }
        // A fresh session per call, so nothing from an earlier dictation carries over.
        let session = LanguageModelSession(
            // The message wording was tuned for this model: see docs/superpowers/model-shortlist.md.
            model: Self.model, instructions: CleanupPrompt.instructionsWithExamples(for: .message))
        let options = GenerationOptions.steady(maxTokens: TokenBudget.maxOutputTokens(for: raw))
        var latest = ""
        for try await snapshot in session.streamResponse(to: CleanupPrompt.user(raw), options: options) {
            latest = snapshot.content
            onPartial(latest)
        }
        return latest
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
