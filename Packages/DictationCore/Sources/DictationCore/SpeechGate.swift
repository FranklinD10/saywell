import Foundation

/// Tells from the loudness alone when somebody starts to read a line and when they are done, so
/// that the next line can come up by itself.
public struct SpeechGate: Sendable {
    public enum State: Sendable, Equatable { case waiting, speaking, finished }

    public private(set) var state = State.waiting
    /// How loud the room is, in decibels. Learned while nobody speaks.
    private var room = -45.0
    private var loudFor = 0.0
    private var quietFor = 0.0
    private var openFor = 0.0

    /// This much silence ends a line. People pause for less between words.
    public static let pause = 1.1
    /// Shorter noises are a cough or a tap.
    static let shortest = 0.22
    /// A line still going after this ends by itself: the room is noisy.
    static let longest = 14.0

    public init() {}

    /// `decibels` is the loudness of the next `seconds` of sound.
    @discardableResult
    public mutating func hear(decibels: Double, seconds: Double) -> State {
        guard state != .finished else { return state }
        let isLoud = decibels > max(room + (state == .speaking ? 7 : 10), -52)
        if !isLoud { room += (decibels - room) * min(1, seconds * (decibels < room ? 6 : 1.5)) }
        if isLoud { loudFor += seconds }
        quietFor = isLoud ? 0 : quietFor + seconds
        switch state {
        case .waiting:
            if loudFor > 0.06 { state = .speaking } else if quietFor > 0.3 { loudFor = 0 }
        case .speaking:
            openFor += seconds
            if quietFor >= Self.pause {
                if loudFor < Self.shortest {
                    // Not speech after all.
                    (state, loudFor, openFor) = (.waiting, 0, 0)
                } else {
                    state = .finished
                }
            } else if openFor > Self.longest {
                state = .finished
            }
        case .finished: break
        }
        return state
    }

    /// Ready for the next line. What was learned about the room stays.
    public mutating func reset() { (state, loudFor, quietFor, openFor) = (.waiting, 0, 0, 0) }
}
