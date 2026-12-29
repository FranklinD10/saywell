import DictationCore
import Foundation
import FoundationModels

/// Rewrites text with Apple's on-device model, which runs inside the keyboard.
/// On-device only: this never uses Private Cloud Compute.
enum AppleRewriter {
    static var isAvailable: Bool { AppleCleaner.isAvailable }

    /// The model's answer, not yet checked.
    static func answer(to text: String, notes: AskNotes, style: Rewrite.Style) async throws -> String {
        let instructions = Rewrite.instructions(for: style)
        let prompt = Rewrite.user(text, note: notes.note, before: notes.before(text, forGemini: false))
        #if DEBUG
            if Scripted.isOn {
                return try await AppleAI.book.answer(.init(instructions: instructions, prompt: prompt)) {
                    try await Task.sleep(for: .seconds(Scripted.thinks))
                    return Scripted.rewrite(style: style) ?? text
                }
            }
        #endif
        return try await AppleAI.answer(
            to: prompt, instructions: instructions, maxTokens: TextStats.words(text).count * 3 + 40)
    }
}

/// Rewrites text with the AI the user picked, or with Apple's when that one can't.
enum Rewriter {
    enum Outcome: Sendable {
        /// The new text, and anything the user should know about how it was made.
        case done(String, note: String?)
        case failed(String)
    }

    static let timeLimit: Duration = .seconds(8)

    /// Called when the speaker starts to talk, so that the AI is awake by the time they stop, and
    /// once there is a text whose tone may be changed next.
    static func getReady(for tone: Tone) {
        #if DEBUG
            if Scripted.isOn { return }
        #endif
        let instructions = tone.style.map(Rewrite.instructions) ?? AppleCleaner.instructions
        Task.detached(priority: .userInitiated) {
            Brain.geminiClient()?.connect()
            // Also behind Gemini, for when the internet is slow.
            if AppleRewriter.isAvailable { ReadySession.prepare(instructions) }
        }
    }

    /// `isTone` is true when the speaker picked a tone for a dictation: text that already reads
    /// that way then comes back unchanged instead of counting as a failure. `notes` has the words that
    /// may have been misheard, which the AI settles along the way, and how this person writes.
    @concurrent static func rewrite(
        _ text: String, style: Rewrite.Style, isTone: Bool, notes: AskNotes = AskNotes()
    ) async -> Outcome {
        // One or two words don't get any shorter.
        if style == .shorter, isTone, TextStats.words(text).count <= 2 { return .done(text, note: nil) }
        func fit(_ answer: String) -> String? {
            let text = VoiceMemory.settled(text, doubts: notes.doubts, by: answer)
            return isTone
                ? Rewrite.acceptTone(original: text, rewritten: answer, style: style)
                : Rewrite.accept(original: text, rewritten: answer, style: style)
        }
        #if DEBUG
            if Scripted.isOn {
                guard let answer = try? await AppleRewriter.answer(to: text, notes: notes, style: style), let result = fit(answer)
                else { return .failed("The test's answer didn't fit.") }
                return .done(result, note: nil)
            }
        #endif
        var note: String?
        if let gemini = Brain.geminiClient(notes: notes) {
            do {
                let limit: Duration = AppleRewriter.isAvailable ? .seconds(5) : timeLimit
                let answer = try await limited(to: limit) { try await gemini.rewrite(text, style: style) }
                if let result = fit(answer) { return .done(result, note: nil) }
                note = "Gemini's answer didn't fit."
            } catch {
                note = Brain.message(for: error)
            }
        }
        // A small model can take something over from the messages it is shown. Then it doesn't fit, and it
        // gets a second try without them. The same question again costs nothing.
        for notes in [notes, AskNotes(doubts: notes.doubts)] where !Task.isCancelled && AppleRewriter.isAvailable {
            guard let answer = try? await limited(to: note == nil ? timeLimit : .seconds(5), { try await AppleRewriter.answer(to: text, notes: notes, style: style) })
            else { break }
            if let result = fit(answer) { return .done(result, note: note.map { $0 + " Used Apple's AI instead." }) }
        }
        return .failed(note ?? "The AI couldn't change that.")
    }

    private static func limited(to limit: Duration, _ work: @escaping @Sendable () async throws -> String) async throws -> String {
        try await withThrowingTaskGroup(of: String.self) { group in
            group.addTask { try await work() }
            group.addTask {
                try await Task.sleep(for: limit)
                throw CleanerError.timedOut
            }
            defer { group.cancelAll() }
            return try await group.next() ?? ""
        }
    }
}

#if DEBUG
    /// Stand-ins for the voice and the AI, which a simulator doesn't have. Only in debug builds,
    /// and only when a test asks for them.
    enum Scripted {
        static var isOn: Bool { DictateLink.defaults.bool(forKey: "scripted") }
        /// What is heard at each tap of the mic, one after the other. The last one is repeated.
        static var speech: String {
            let list = (DictateLink.defaults.string(forKey: "says") ?? "").split(separator: "|").map(String.init)
            guard !list.isEmpty else { return "um hey i cant come to the the meeting tonight sorry" }
            let launch = DictateLink.defaults.string(forKey: "saysSince")
            if launch != heardSince { (heardSince, heard) = (launch, 0) }
            defer { heard += 1 }
            return list[min(heard, list.count - 1)]
        }
        nonisolated(unsafe) private static var heard = 0
        nonisolated(unsafe) private static var heardSince: String?
        /// A spoken sentence that the script which runs the tests puts here, for the open engine.
        static var sound: URL? {
            guard DictateLink.defaults.bool(forKey: "readsSound") else { return nil }
            return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: DictateLink.group)?.appendingPathComponent("try.wav")
        }

        /// Whether a dictation goes the whole way, from the mic to the checkmark, instead of being
        /// heard at once.
        static var listens: Bool { isOn && DictateLink.defaults.bool(forKey: "listens") }
        /// How many seconds the AI takes.
        static var thinks: Double { DictateLink.defaults.double(forKey: "thinks") }

        static func rewrite(style: Rewrite.Style) -> String? {
            switch style {
            // With the blanks that a model likes to leave, which must never be typed.
            case .formal:
                "Good evening [Recipient's Name],\n\nI am unable to attend the meeting tonight.\n\nBest regards,\n[Your Name]"
            case .casual: "Hey, can't make it tonight, sorry!"
            case .shorter: "Can't come tonight, sorry."
            case .own: "Can't make the meeting tonight. Over."
            case .fix: nil
            }
        }
    }
#endif
