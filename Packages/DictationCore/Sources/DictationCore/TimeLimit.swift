import Foundation

public struct TimedOut: Error {
    public init() {}
}

/// Waits for `work` no longer than `limit`. Work that ignores being cancelled is left behind.
public func withTimeLimit<Value: Sendable>(
    _ limit: Duration, _ work: @escaping @Sendable () async throws -> Value
) async throws -> Value {
    let race = Race()
    let task = Task { try await work() }
    return try await withCheckedThrowingContinuation { continuation in
        Task {
            let result = await task.result
            if race.close() { continuation.resume(with: result) }
        }
        Task {
            try? await Task.sleep(for: limit)
            if race.close() {
                task.cancel()
                continuation.resume(throwing: TimedOut())
            }
        }
    }
}
