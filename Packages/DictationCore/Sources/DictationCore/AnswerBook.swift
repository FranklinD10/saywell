import Foundation
import Synchronization

/// The AI's answers to what it was asked lately. The same thing is never asked twice: a known
/// answer comes back at once, and one that is being worked on is waited for. That lets the keyboard
/// ask ahead, while the speaker pauses, and use the answer if that was all they had to say.
public final class AnswerBook: Sendable {
    public struct Question: Hashable, Sendable {
        let instructions: String
        let prompt: String

        public init(instructions: String, prompt: String) {
            self.instructions = instructions
            self.prompt = prompt
        }
    }

    private struct Entry {
        let question: Question
        let number: Int
        var answer: String?
        var work: Task<Void, Never>?
        var waiting: [Int: CheckedContinuation<String, any Error>] = [:]
    }

    private struct State {
        var entries: [Entry] = []
        var count = 0
    }

    private let state = Mutex(State())
    private let most: Int

    /// `most` is how many answers are kept.
    public init(most: Int = 12) { self.most = most }

    /// Calls `ask` only when nobody asked this before, and cancels that when nobody waits for the
    /// answer any more. What went wrong is not kept, so it can be asked again.
    public func answer(_ question: Question, ask: @escaping @Sendable () async throws -> String) async throws -> String {
        let ticket = state.withLock { state in
            state.count += 1
            return state.count
        }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let known = state.withLock { state -> String? in
                    if let index = state.entries.firstIndex(where: { $0.question == question }) {
                        if let answer = state.entries[index].answer { return answer }
                        state.entries[index].waiting[ticket] = continuation
                        return nil
                    }
                    var entry = Entry(question: question, number: ticket)
                    entry.waiting[ticket] = continuation
                    entry.work = Task { await self.work(on: ticket, ask) }
                    state.entries.append(entry)
                    return nil
                }
                if let known { continuation.resume(returning: known) }
                // It may have been called off before it was in line.
                if Task.isCancelled { leave(ticket) }
            }
        } onCancel: {
            leave(ticket)
        }
    }

    /// Drops the answers, for when the keyboard closes.
    public func forget() {
        state.withLock { $0.entries.removeAll { $0.answer != nil } }
    }

    private func work(on number: Int, _ ask: @Sendable () async throws -> String) async {
        let result: Result<String, any Error>
        do {
            let answer = try await ask()
            // An AI that is cut short may hand over what it has so far, and that is no answer.
            try Task.checkCancellation()
            result = .success(answer)
        } catch {
            result = .failure(error)
        }
        let waiting = state.withLock { state -> [CheckedContinuation<String, any Error>] in
            guard let index = state.entries.firstIndex(where: { $0.number == number }) else { return [] }
            let waiting = Array(state.entries[index].waiting.values)
            guard case .success(let answer) = result else {
                state.entries.remove(at: index)
                return waiting
            }
            state.entries[index].answer = answer
            state.entries[index].work = nil
            state.entries[index].waiting = [:]
            if state.entries.filter({ $0.answer != nil }).count > most, let oldest = state.entries.firstIndex(where: { $0.answer != nil }) {
                state.entries.remove(at: oldest)
            }
            return waiting
        }
        for one in waiting { one.resume(with: result) }
    }

    /// Stops waiting. The last one to go takes the work along.
    private func leave(_ ticket: Int) {
        let (one, work) = state.withLock { state -> (CheckedContinuation<String, any Error>?, Task<Void, Never>?) in
            guard let index = state.entries.firstIndex(where: { $0.waiting[ticket] != nil }) else { return (nil, nil) }
            let one = state.entries[index].waiting.removeValue(forKey: ticket)
            guard state.entries[index].waiting.isEmpty else { return (one, nil) }
            return (one, state.entries.remove(at: index).work)
        }
        work?.cancel()
        one?.resume(throwing: CancellationError())
    }
}
