import Foundation

/// Tells from the loudness alone when somebody starts to read a line and when they are done, so
/// that the next line can come up by itself.
public struct SpeechGate: Sendable {
    public enum State: Sendable, Equatable {
        case waiting, speaking, finished
        /// It went on and on: music, or somebody else who talks. That is no reading of the line.
        case tooLong
    }

    public private(set) var state = State.waiting
    /// How loud the room is, in decibels. Learned while nobody speaks.
    private var room = -45.0
    private var loudFor = 0.0
    private var quietFor = 0.0
    /// What was heard since somebody started to speak.
    private var line: [(decibels: Double, seconds: Double)] = []

    /// This much silence ends a line. People pause for less between words.
    public static let pause = 1.1
    /// Shorter noises are a cough or a tap.
    static let shortest = 0.22
    /// Nobody speaks this long without a quieter moment. When there is none, the room got louder.
    static let breath = 2.5
    /// Far longer than any line takes.
    static let longest = 25.0

    public init() {}

    /// `decibels` is the loudness of the next `seconds` of sound.
    @discardableResult
    public mutating func hear(decibels: Double, seconds: Double) -> State {
        guard state == .waiting || state == .speaking else { return state }
        let isLoud = isLoud(decibels)
        if !isLoud { room += (decibels - room) * min(1, seconds * (decibels < room ? 6 : 1.5)) }
        if isLoud { loudFor += seconds }
        quietFor = isLoud ? 0 : quietFor + seconds
        guard state == .speaking else {
            if loudFor > 0.06 {
                state = .speaking
                line = [(decibels, seconds)]
            } else if quietFor > 0.3 {
                loudFor = 0
            }
            return state
        }
        line.append((decibels, seconds))
        noticeNoise()
        if state == .speaking, quietFor >= Self.pause {
            if loudFor < Self.shortest { reset() } else { state = .finished }
        } else if line.reduce(0, { $0 + $1.seconds }) > Self.longest {
            state = .tooLong
        }
        return state
    }

    private func isLoud(_ decibels: Double) -> Bool { decibels > max(room + (state == .speaking ? 7 : 10), -52) }

    /// Steady noise, such as a fan that was switched on, sounds like somebody who never stops.
    /// Speech has quiet moments all the time, so the quietest one shows how loud the room is now.
    private mutating func noticeNoise() {
        var (lately, quietest) = (0.0, Double.infinity)
        for part in line.reversed() where lately < Self.breath {
            lately += part.seconds
            quietest = min(quietest, part.decibels)
        }
        guard lately >= Self.breath - 0.001, isLoud(quietest) else { return }
        room = quietest
        loudFor = line.reduce(0) { $0 + (isLoud($1.decibels) ? $1.seconds : 0) }
        // It was the noise alone.
        if loudFor < Self.shortest { reset() }
    }

    /// Ready for the next line. What was learned about the room stays.
    public mutating func reset() { (state, loudFor, quietFor, line) = (.waiting, 0, 0, []) }
}
