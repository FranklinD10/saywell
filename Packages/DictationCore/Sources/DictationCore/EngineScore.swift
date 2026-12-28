import Foundation

/// How well one speech engine understood the lines somebody read out.
public struct EngineScore: Codable, Sendable, Equatable {
    public var engine: String
    public var mistakes: Int
    public var words: Int
    /// How long it took for a line, on average.
    public var seconds: Double

    public init(engine: String, mistakes: Int, words: Int, seconds: Double) {
        self.engine = engine
        self.mistakes = mistakes
        self.words = words
        self.seconds = seconds
    }

    public var right: Int { max(0, words - mistakes) }

    /// Adds up what one engine heard, line by line.
    public init?(engine: String, lines: [(line: String, heard: String, seconds: Double)]) {
        guard !lines.isEmpty else { return nil }
        let matches = lines.map { WordMatch(meant: $0.line, heard: $0.heard) }
        self.init(
            engine: engine, mistakes: matches.reduce(0) { $0 + $1.mistakes }, words: matches.reduce(0) { $0 + $1.words },
            seconds: lines.reduce(0) { $0 + $1.seconds } / Double(lines.count))
    }

    /// One or two words more or less is luck: another engine has to do better than that.
    public static let clearlyBetter = 3

    /// The engine to use from now on. `scores` must be of the same lines. Of two that did equally
    /// well, the one listed first wins.
    public static func pick(_ scores: [EngineScore], current: String) -> String {
        guard let best = scores.min(by: { $0.mistakes < $1.mistakes }) else { return current }
        guard let mine = scores.first(where: { $0.engine == current }) else { return best.engine }
        return mine.mistakes - best.mistakes >= clearlyBetter ? best.engine : current
    }
}
