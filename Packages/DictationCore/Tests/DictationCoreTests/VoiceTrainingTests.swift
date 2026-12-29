import Foundation
import Testing
@testable import DictationCore

@Suite struct CorrectionWatchTests {
    private func lesson(_ typed: String, heard: String? = nil, swapped: [Mishearing] = [], boxes: [String]) -> VoiceMemory {
        var watch = CorrectionWatch(typed: typed, heard: heard ?? typed, swapped: swapped)
        boxes.forEach { watch.look(at: $0) }
        var memory = VoiceMemory()
        _ = watch.teach(&memory)
        return memory
    }

    @Test func aWordPutRightBeforeSending() {
        let memory = lesson("Please make it former for me.", boxes: [
            "Please make it former for me.", "Please make it for me.", "Please make it form for me.", "Please make it formal for me.", "",
        ])
        #expect(memory.mishearings.map(\.id) == ["former > formal"])
    }

    /// A game's box still holds the messages before it.
    @Test func aMessageAfterOthers() {
        let memory = lesson("Bring the tree boxes now", boxes: [
            "      hello there everyone Bring the tree boxes now", "      hello there everyone Bring the three boxes now",
        ])
        #expect(memory.mishearings.map(\.id) == ["tree > three"])
    }

    @Test func nothingToLearn() {
        #expect(lesson("Please make it former for me.", boxes: ["Please make it former for me.", ""]).mishearings.isEmpty)
        #expect(lesson("Please make it former for me.", boxes: []).mishearings.isEmpty)
        #expect(lesson("Please make it former for me.", boxes: ["Something else entirely was written here"]).mishearings.isEmpty)
        // The word came from the AI, not from the speaker.
        #expect(lesson("Kindly make it former.", heard: "please make it nice", boxes: ["Kindly make it formal."]).mishearings.isEmpty)
    }

    @Test func itKnowsWhenTheMessageIsGone() {
        var watch = CorrectionWatch(typed: "See you there at ten", heard: "", swapped: [])
        watch.look(at: "")
        #expect(!watch.isOver)
        watch.look(at: "See you there at ten")
        #expect(!watch.isOver)
        watch.look(at: "")
        #expect(watch.isOver)
    }
}

@Suite struct DoubtTests {
    private let doubts = [VoiceMemory.Doubt(heard: "cold", meant: "called")]

    @Test func theNoteNamesBothWords() {
        #expect(VoiceMemory.note(for: []) == nil)
        #expect(VoiceMemory.note(for: doubts)?.contains("\"cold\" when this speaker says \"called\"") == true)
    }

    @Test func theAnswerSettlesIt() {
        #expect(VoiceMemory.settled("He cold me", doubts: doubts, by: "He called me.") == "He called me")
        #expect(VoiceMemory.settled("It is cold", doubts: doubts, by: "It is cold.") == "It is cold")
    }

    /// The guard normally refuses a word that wasn't said, unless it sounds like the one that was.
    @Test func aSettledWordPassesTheGuard() async {
        struct Fixed: Cleaner {
            let name = "fixed"
            var answer = "He called me last night."
            func clean(_ raw: String, onPartial: @escaping @Sendable (String) -> Void) async throws -> String { answer }
        }
        let raw = "he cold me last night"
        let with = await CleanupPipeline(cleaner: Fixed(), guardLevel: .strict, doubts: doubts).run(raw) { _ in }
        #expect(with.text == "He called me last night.")
        let without = await CleanupPipeline(cleaner: Fixed(answer: "He phoned me last night."), guardLevel: .strict).run(raw) { _ in }
        #expect(!without.text.contains("phoned"))
    }
}

@Suite struct SpeechGateTests {
    /// Seconds of sound at one loudness, in pieces of a tenth.
    private func feed(_ gate: inout SpeechGate, _ decibels: Double, _ seconds: Double) {
        for _ in 0..<Int((seconds * 10).rounded()) { gate.hear(decibels: decibels, seconds: 0.1) }
    }

    @Test func aLineIsOverAfterAPause() {
        var gate = SpeechGate()
        feed(&gate, -60, 1)
        #expect(gate.state == .waiting)
        feed(&gate, -22, 1)
        #expect(gate.state == .speaking)
        feed(&gate, -60, 0.6)
        #expect(gate.state == .speaking)
        feed(&gate, -24, 0.8)
        feed(&gate, -60, 1.3)
        #expect(gate.state == .finished)
        gate.reset()
        #expect(gate.state == .waiting)
    }

    @Test func aNoisyRoom() {
        var gate = SpeechGate()
        feed(&gate, -40, 3)
        #expect(gate.state == .waiting)
        feed(&gate, -18, 1.5)
        feed(&gate, -40, 1.3)
        #expect(gate.state == .finished)
    }

    @Test func aTapIsNotALine() {
        var gate = SpeechGate()
        feed(&gate, -60, 0.5)
        feed(&gate, -15, 0.1)
        feed(&gate, -60, 2)
        #expect(gate.state == .waiting)
    }

    /// Somebody already talking when it starts, and a voice from across the table.
    @Test func talkingAtOnceAndQuietly() {
        var gate = SpeechGate()
        feed(&gate, -30, 1)
        #expect(gate.state == .speaking)
        var far = SpeechGate()
        feed(&far, -62, 1)
        feed(&far, -42, 1)
        #expect(far.state == .speaking)
    }

    /// A fan is no reading of the line, and doesn't keep the next one from being heard.
    @Test func steadyNoiseIsNotALine() {
        var gate = SpeechGate()
        feed(&gate, -60, 2)
        feed(&gate, -32, 20)
        #expect(gate.state == .waiting)
        feed(&gate, -14, 1.5)
        #expect(gate.state == .speaking)
        feed(&gate, -32, 1.3)
        #expect(gate.state == .finished)
    }

    /// The noise starts together with the line.
    @Test func aLineReadIntoNewNoise() {
        var gate = SpeechGate()
        feed(&gate, -60, 1)
        feed(&gate, -16, 1.8)
        feed(&gate, -34, 0.9)
        #expect(gate.state == .speaking)
        feed(&gate, -34, 1.5)
        #expect(gate.state == .finished)
    }

    /// Read slowly, with short stops and a voice that goes up and down.
    @Test func aSlowReader() {
        var gate = SpeechGate()
        feed(&gate, -58, 1)
        for _ in 0..<9 {
            for loudness in [-18.0, -24, -15, -29, -20, -33, -17] { feed(&gate, loudness, 0.1) }
            feed(&gate, -55, 0.8)
            #expect(gate.state == .speaking)
        }
        feed(&gate, -55, 0.5)
        #expect(gate.state == .finished)
    }

    @Test func aRadioIsNotALine() {
        var gate = SpeechGate()
        for _ in 0..<30 { feed(&gate, -20, 0.6); feed(&gate, -50, 0.5) }
        #expect(gate.state == .tooLong)
        gate.reset()
        #expect(gate.state == .waiting)
    }
}

@Suite struct EngineScoreTests {
    private func score(_ engine: String, _ mistakes: Int) -> EngineScore {
        EngineScore(engine: engine, mistakes: mistakes, words: 150, seconds: 1)
    }

    @Test func aClearWinnerTakesOver() {
        #expect(EngineScore.pick([score("a", 12), score("b", 11), score("c", 8)], current: "a") == "c")
        #expect(EngineScore.pick([score("a", 12), score("b", 10)], current: "a") == "a")
        #expect(EngineScore.pick([score("b", 10), score("c", 10)], current: "a") == "b")
        #expect(EngineScore.pick([], current: "a") == "a")
    }

    @Test func linesAddUp() {
        let score = EngineScore(engine: "a", lines: [("Make it formal.", "Make it former", 1), ("Call me at ten.", "call me at 10", 3)])
        #expect(score == EngineScore(engine: "a", mistakes: 1, words: 7, seconds: 2))
        #expect(EngineScore(engine: "a", lines: []) == nil)
    }
}

@Suite struct ReadingLinesTests {
    @Test func theLinesAreUsable() {
        let sets = [ReadingSet.test] + ReadingSet.practice
        #expect(ReadingSet.test.lines.count == 20)
        #expect(Set(sets.map(\.id)).count == sets.count)
        let all = sets.flatMap(\.lines)
        #expect(Set(all.map(\.id)).count == all.count)
        for line in all { #expect((2...12).contains(TextStats.words(line.text).count), "\(line.text)") }
    }

    /// "5:30" for "half past five" is no mishearing, and "13" for "30" is too risky to swap.
    @Test func numbersTeachNothing() {
        var memory = VoiceMemory()
        memory.learn(line: "Wake me up at half past five.", heard: "Wake me up at 5:30.")
        memory.learn(line: "There are thirty of us.", heard: "There are 13 of us.")
        #expect(memory.mishearings.isEmpty)
        memory.learn(line: "Turn on the Wi-Fi.", heard: "Turn on the wifi.")
        #expect(memory.mishearings.map(\.id) == ["wifi > Wi-Fi"])
    }

    @Test func ownWords() {
        #expect(ReadingSet.own([]) == nil)
        #expect(ReadingSet.own(["GitHub"])?.lines.map(\.text) == ["This is about GitHub.", "GitHub is what I said."])
    }

    /// Read out well, a line has no mistakes, however it is written down.
    @Test func everyLineMatchesItself() {
        for line in (ReadingSet.practice + [.test]).flatMap(\.lines) {
            #expect(WordMatch(meant: line.text, heard: line.text.lowercased()).mistakes == 0)
        }
        #expect(WordMatch(meant: "Meet me at a quarter to eight.", heard: "Meet me at a quarter to 8.").mistakes == 0)
        #expect(WordMatch(meant: "Give me two hundred and fifty.", heard: "Give me 250.").mistakes == 0)
        #expect(WordMatch(meant: "I was born in nineteen ninety.", heard: "I was born in 1990.").mistakes == 0)
        #expect(WordMatch(meant: "My number ends in four seven two.", heard: "My number ends in 472.").mistakes == 0)
        #expect(WordMatch(meant: "The first of August is a Monday.", heard: "The 1st of August is a Monday.").mistakes == 0)
        #expect(WordMatch(meant: "That is not normal.", heard: "That's not normal.").mistakes == 0)
        #expect(WordMatch(meant: "It costs fifty dollars.", heard: "It costs $15.").mistakes == 1)
        #expect(WordMatch(meant: "I will send you an email.", heard: "I'll send you an e-mail.").mistakes == 0)
        #expect(WordMatch(meant: "Turn on the Wi-Fi.", heard: "Turn on the wifi.").mistakes == 0)
    }
}

@Suite struct WaveFileTests {
    @Test func theHeaderIsRight() {
        let data = WaveFile.data(samples: [0, 1, -1], sampleRate: 16_000)
        #expect(data.count == 50)
        #expect(String(decoding: data[0..<4], as: UTF8.self) == "RIFF")
        #expect(data[24..<28].elementsEqual([0x80, 0x3E, 0, 0]))
        #expect(data[44..<50].elementsEqual([0, 0, 1, 0, 0xFF, 0xFF]))
    }
}
