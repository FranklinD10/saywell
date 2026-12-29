import DictationCore
import Foundation
import FoundationModels
import Synchronization

/// Cleanup with the model built into iOS. On-device only: this never uses Private Cloud Compute.
final class AppleCleaner: Cleaner {
    let name = "apple"
    private let notes: AskNotes

    init(notes: AskNotes = AskNotes()) { self.notes = notes }

    /// Set to change what people wrote without judging it. The usual setting refuses ordinary
    /// chat from games, such as talk of a robbery or a fight.
    static let model = SystemLanguageModel(guardrails: .permissiveContentTransformations)
    static var isAvailable: Bool { model.isAvailable }
    /// The message wording was tuned for this model on real transcripts.
    static let instructions = CleanupPrompt.instructionsWithExamples(for: .message)

    func clean(_ raw: String, onPartial: @escaping @Sendable (String) -> Void) async throws -> String {
        guard Self.isAvailable else { throw CleanerError.unavailable }
        return try await AppleAI.answer(
            to: CleanupPrompt.user(raw, note: notes.note, before: notes.before(raw, forGemini: false)), instructions: Self.instructions,
            maxTokens: TokenBudget.maxOutputTokens(for: raw), onPartial: onPartial)
    }
}

/// Apple's model on this device, which is never asked the same thing twice.
enum AppleAI {
    static let book = AnswerBook()

    static func answer(
        to prompt: String, instructions: String, maxTokens: Int, onPartial: @escaping @Sendable (String) -> Void = { _ in }
    ) async throws -> String {
        try await book.answer(.init(instructions: instructions, prompt: prompt)) {
            let session = ReadySession.take(instructions)
            var latest = ""
            do {
                // Streamed so that it stops at once when it is cancelled or runs out of time.
                for try await snapshot in session.streamResponse(to: prompt, options: .steady(maxTokens: maxTokens)) {
                    latest = snapshot.content
                    onPartial(latest)
                }
            } catch {
                // iOS can limit how much something in the background asks. What people wait for goes first then.
                if Mirror(reflecting: error).children.first?.label == "rateLimited" {
                    restsUntil.withLock { $0 = .now + 600 }
                }
                throw error
            }
            return latest
        }
    }

    /// False while iOS holds the questions back.
    static var canWorkAhead: Bool { restsUntil.withLock { $0 < .now } }
    private static let restsUntil = Mutex(Date.distantPast)

    /// For when the keyboard closes.
    static func forget() {
        book.forget()
        ReadySession.forget()
    }
}

/// Sessions with Apple's model, made ready before they are needed. Loading the model and reading
/// the instructions is most of the wait for a short message.
enum ReadySession {
    private struct Waiting {
        let instructions: String
        let session: LanguageModelSession
    }
    /// At most two: for what is being said, and for the tone that is likely tapped next.
    private static let waiting = Mutex<[Waiting]>([])

    static func prepare(_ instructions: String) {
        guard AppleCleaner.isAvailable, !waiting.withLock({ $0.contains { $0.instructions == instructions } }) else { return }
        let session = LanguageModelSession(model: AppleCleaner.model, instructions: instructions)
        session.prewarm()
        let ready = Waiting(instructions: instructions, session: session)
        waiting.withLock { held in
            held.append(ready)
            if held.count > 2 { held.removeFirst() }
        }
    }

    /// Each session answers once, so that nothing from an earlier message carries over.
    static func take(_ instructions: String) -> LanguageModelSession {
        let ready = waiting.withLock { held in
            held.firstIndex { $0.instructions == instructions }.map { held.remove(at: $0) }
        }
        return ready?.session ?? LanguageModelSession(model: AppleCleaner.model, instructions: instructions)
    }

    static func forget() { waiting.withLock { $0 = [] } }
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
