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
        let options = GenerationOptions(
            samplingMode: .greedy, maximumResponseTokens: TokenBudget.maxOutputTokens(for: raw))
        var latest = ""
        for try await snapshot in session.streamResponse(to: CleanupPrompt.user(raw), options: options) {
            latest = snapshot.content
            onPartial(latest)
        }
        return latest
    }
}
