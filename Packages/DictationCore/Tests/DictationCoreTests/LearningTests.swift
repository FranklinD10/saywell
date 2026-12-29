import Foundation
import Testing

@testable import DictationCore

@Suite struct LearningTests {
    private func memory(_ messages: SentMessage...) -> MessageMemory { memory(messages) }
    private func memory(_ messages: [SentMessage]) -> MessageMemory {
        messages.reduce(into: MessageMemory()) { $0.learn($1) }
    }

    // MARK: What is learned from

    @Test(arguments: ["/mute 12 30 spam", "  /kick 5", "Do this:\n/kick 5", "1234", "   ", String(repeating: "word ", count: 121)])
    func thisTeachesNothing(sent: String) {
        var memory = MessageMemory()
        let didLearn = memory.learn(.init(sent: sent))
        #expect(!didLearn)
        #expect(memory == MessageMemory())
    }

    @Test func theSameMessageIsKeptOnce() {
        let memory = memory(
            .init(heard: "thank you for waiting", wrote: "Thank you for waiting.", sent: "Thank you for waiting."), .init(sent: "On my way!"),
            .init(sent: "thank you for waiting"))
        #expect(memory.messages.map(\.sent) == ["On my way!", "thank you for waiting"])
        #expect(memory.messages.last?.times == 2)
        #expect(memory.messages.last?.heard == "thank you for waiting")
        #expect(memory.count == 3)
    }

    @Test func theOldestMakeRoom() {
        let memory = memory((0..<450).map { .init(sent: "Message \($0) for you") })
        #expect(memory.messages.count == 400)
        #expect(memory.messages.first?.sent == "Message 50 for you")
        #expect(memory.count == 450)
    }

    /// A dictation in the middle of a longer text can't be compared with all of it.
    @Test func aPartIsNotTheWhole() {
        let memory = memory(.init(heard: "see you", wrote: "See you.", sent: "I typed all of this by myself and only then said see you"))
        #expect(memory.messages.first?.heard == nil)
        #expect(memory.messages.first?.isUnchanged == nil)
    }

    // MARK: Said before

    @Test func whatWasSaidBeforeComesOutTheSame() {
        let memory = memory(
            .init(heard: "he cold me about the report", wrote: "He cold me about the report.", sent: "He called me about the report."))
        #expect(memory.known(for: "He cold me about the report.", tone: "clean") == "He called me about the report.")
        #expect(memory.known(for: "He cold me about the report", tone: "formal") == nil)
        #expect(memory.known(for: "He cold me about the car", tone: "clean") == nil)
    }

    @Test(arguments: [
        ("please wait for me", "Please wait for me.", "Please wait for me, Peter."), ("please wait for me", "Please wait for me.", "Please wait 5 minutes for me."),
        ("i can come to the shop", "I can come to the shop.", "I can't come to the shop."),
        ("bring 5 boxes to the shop", "Bring 5 boxes to the shop.", "Bring boxes to the shop."),
        ("bring the boxes to the shop now", "Bring the boxes to the shop now.", "Bring them."),
    ])
    func whatWasAddedByHandIsNotRepeated(heard: String, wrote: String, sent: String) {
        #expect(memory(.init(heard: heard, wrote: wrote, sent: sent)).known(for: heard, tone: "clean") == nil)
    }

    /// The last way it was sent counts.
    @Test func aSecondCorrectionReplacesTheFirst() {
        let heard = "thank you for you patients today"
        let memory = memory(
            .init(heard: heard, wrote: "Thank you for you patients today.", sent: "Thank you for you patience today."),
            .init(heard: heard, wrote: "Thank you for you patience today.", sent: "Thank you for your patience today."))
        #expect(memory.known(for: heard, tone: "clean") == "Thank you for your patience today.")
    }

    // MARK: Shown to an AI

    @Test func onlyMessagesLikeItAreShown() throws {
        #expect(MessageMemory().examples(like: "hello there", tone: "clean", most: 5).isEmpty)
        let good = memory(
            .init(heard: "i am looking into the report", wrote: "I am looking into the report.", sent: "I am looking into the report."),
            .init(heard: "we can play football on the beach", wrote: "We can play football on the beach.", sent: "We can play football on the beach."),
            .init(heard: "the report 45 is closed", wrote: "The report 45 is closed.", sent: "The report 45 is closed."))
        let two = good.examples(like: "i am still looking into the other report", tone: "clean", most: 5)
        #expect(two.map(\.sent) == ["I am looking into the report."])
        let note = try #require(MessageMemory.note(examples: two, names: ["Kwaku"]))
        #expect(note.contains("Sent: I am looking into the report.") && note.contains("Kwaku"))
        #expect(MessageMemory.note(examples: []) == nil)
        #expect(CleanupPrompt.user("hello", before: note).hasSuffix("<transcript>\nhello\n</transcript>"))
        #expect(Rewrite.user("hello", note: "n", before: note).hasSuffix("<text>\nhello\n</text>\nn"))
    }

    // MARK: The words somebody uses

    private var regulars: MessageMemory {
        memory([
            "I am still waiting for the report.", "Kwaku is still at the garage.", "Please send Kwaku the video.", "The garage is closed today.",
            "Ask Kwaku about the garage.", "Are you still waiting?",
        ].map { .init(sent: $0) })
    }

    @Test func anOwnWordThatSoundsTheSameIsADoubt() {
        let own = OwnLanguage(regulars)
        #expect(own.doubts(in: "I am steel waiting for you", sense: .none) == [.init(heard: "steel", meant: "still")])
        #expect(own.doubts(in: "He is at the carriage", sense: .none).map(\.meant) == ["garage"])
        // Words this person uses, the same word in another form, and words nothing sounds like.
        #expect(own.doubts(in: "The videos and reports are still closed", sense: .none).isEmpty)
        #expect(own.doubts(in: "Bring some water tomorrow", sense: .none).isEmpty)
        #expect(own.doubts(in: "I am steel waiting", sense: .none, besides: ["steel"]).isEmpty)
        #expect(OwnLanguage(memory(.init(sent: "I am still waiting"))).doubts(in: "I am steel waiting", sense: .none).isEmpty)
    }

    /// What the rest of the language says counts too.
    @Test func aWordThatFitsBetterIsNoDoubt() {
        let sense = WordSense(support: { word, _, _ in word == "steel" ? 6 : 0 }, isWord: { _ in true })
        #expect(OwnLanguage(regulars).doubts(in: "I am steel waiting for you", sense: sense).isEmpty)
    }

    @Test func doubtsReachTheAI() {
        let heard = Understood("I am steel waiting for you, make it formal", voice: VoiceMemory(), sense: .none, language: OwnLanguage(regulars))
        #expect(heard.original == "I am steel waiting for you" || heard.original == "I am steel waiting for you,")
        #expect(heard.heard.doubts.map(\.meant) == ["still"])
    }

    @Test func namesAndSuggestions() {
        let own = OwnLanguage(regulars, before: OwnLanguage(regulars))
        #expect(own.names == ["Kwaku"])
        #expect(own.next(after: "still", most: 3) == ["waiting"])
        #expect(own.next(after: "the", most: 3).first == "garage")
        #expect(own.completions(of: "kwa", after: nil, most: 2) == ["Kwaku"])
        #expect(own.completions(of: "ga", after: "the", most: 2) == ["garage"])
        #expect(own.uses("Garage") && !own.uses("video"))
        #expect(OwnLanguage.none.names.isEmpty)
    }

    /// The quick way to compare sounds gives the same answers.
    @Test func quickSoundsAreTheSame() {
        let words = ["former", "formal", "cold", "called", "steel", "still", "garage", "carriage", "three", "tree", "patients", "patience", "yes", "no", "a"]
        for first in words {
            for second in words {
                let slow = SoundAlike.score(first, second)
                let quick = SoundAlike.score(SoundAlike.Code(first), SoundAlike.Code(second), atLeast: 0.5)
                #expect(abs(quick - (slow >= 0.5 ? slow : 0)) < 0.0001, "\(first) \(second)")
            }
        }
    }

    /// The macros are in somebody's own words too, so they count from the first day.
    @Test func macrosCountFromDayOne() {
        let texts = ["I am still looking into it.", "Ask Kwaku at the garage.", "Thank you for the report.", "Please send the video.", "Have a nice day."]
        let own = OwnLanguage(MessageMemory(), texts: texts)
        #expect(own.doubts(in: "I am steel waiting", sense: .none).map(\.meant) == ["still"])
        #expect(own.names == ["Kwaku"])
        let set = ReadingSet.messages(texts + ["Report {report ID} is closed now.", "Hi."])
        #expect(set?.lines.map(\.text) == texts)
        #expect(ReadingSet.messages(["Hi there."]) == nil)
    }

    @Test func whatIsSentAgainAndAgain() {
        let memory = memory((0..<3).map { _ in .init(sent: "Thank you for the report.") } + [.init(sent: "On my way now")])
        #expect(memory.often.map(\.sent) == ["Thank you for the report."])
    }

    // MARK: Sent or deleted

    @Test func aMessageIsSentAtOnceAndDeletedBitByBit() {
        var sent = CorrectionWatch(typed: "See you at the shop", heard: "see you at the shop", swapped: [])
        for box in ["See you at the shop", ""] { sent.look(at: box) }
        #expect(sent.isOver && sent.wasSent)
        var deleted = CorrectionWatch(typed: "See you at the shop", heard: "see you at the shop", swapped: [])
        for box in ["See you at the shop", "See you at the", "See you", "", ""] { deleted.look(at: box) }
        #expect(deleted.isOver && !deleted.wasSent)
    }

    /// Half of a message of two words may be wrong.
    @Test func twoWordsAreEnoughToLearnFrom() {
        var watch = CorrectionWatch(typed: "Cold him", heard: "cold him", swapped: [])
        for box in ["Cold him", " him", "Called him"] { watch.look(at: box) }
        var memory = VoiceMemory()
        let didLearn = watch.teach(&memory)
        #expect(didLearn && memory.learned.map(\.id) == ["cold > called"])
        #expect(memory.correct("I cold him. Cold him.", sense: .none).text == "I called him. Called him.")
        var other = CorrectionWatch(typed: "See you", heard: "see you", swapped: [])
        for box in ["See you", "Thank you"] { other.look(at: box) }
        var nothing = VoiceMemory()
        _ = other.teach(&nothing)
        #expect(nothing.learned.isEmpty)
    }

    // MARK: Kept and put back

    @Test func aBackupBringsTheMessagesBack() throws {
        let saved = Backup(madeAt: .now, messages: regulars)
        let found = try #require(try Backup(file: saved.file()))
        var fresh = MessageMemory()
        let kept = try #require(found.messages)
        let counts = (fresh.takeOver(kept), fresh.takeOver(kept))
        #expect(counts == (kept.messages.count, 0))
        #expect(OwnLanguage(fresh).names == ["Kwaku"])
        fresh.forget(fresh.messages[0].id)
        #expect(fresh.messages.count == kept.messages.count - 1)
    }

    // MARK: Day after day

    /// Somebody whose words come out wrong in the same way each time puts them right by hand and sends the
    /// message. The longer it goes on, the less there is to put right, and what came out right stays right.
    @Test func itGetsBetterWithEveryMessage() {
        let mixUps = ["still": "steel", "called": "cold", "patience": "patients", "garage": "carriage", "game": "gain", "bought": "boat"]
        let starts = ["please", "today", "my friend", "tomorrow", "right now"]
        let rests = [
            "he called me about the car", "thank you for your patience", "the game is still open", "she is at the garage", "we bought the car",
            "I called you about the game", "he is still at the garage", "they bought it for the game",
        ]
        let clean = ["my hands are cold", "the boat is on the water", "a steel door", "the patients are at the clinic"]
        var (voice, messages) = (VoiceMemory(), MessageMemory())
        var wrong: [Int] = []
        for round in 0..<5 {
            var count = 0
            for (index, rest) in rests.enumerated() {
                let meant = starts[(index + round) % starts.count] + " " + rest
                let heard = meant.split(separator: " ").map { mixUps[String($0)] ?? String($0) }.joined(separator: " ")
                let understood = Understood(heard, voice: voice, sense: known, language: OwnLanguage(messages))
                let typed = messages.known(for: understood.original, tone: "clean") ?? understood.heard.best
                if typed != meant { count += 1 }
                voice.learn(typed: typed, heard: heard, now: meant, swapped: understood.heard.swapped, isWord: known.isWord)
                messages.learn(.init(heard: heard, wrote: typed, sent: meant))
            }
            wrong.append(count)
        }
        #expect(wrong[0] >= 6, "\(wrong)")
        #expect(wrong[4] == 0, "\(wrong)")
        #expect(zip(wrong, wrong.dropFirst()).allSatisfy { $0 >= $1 }, "\(wrong)")
        for text in clean { #expect(voice.correct(text, sense: known).text == text) }
    }

    /// A little of what the keyboard's word model knows.
    private var known: WordSense {
        let pairs: Set<String> = [
            "are cold", "the boat", "boat is", "steel door", "a steel", "the patients", "patients are", "he called", "called me", "called you", "your patience",
            "the game", "game is", "still open", "is still", "the garage", "we bought", "bought the", "bought it", "they bought",
        ]
        return WordSense(
            support: { word, previous, next in
                (previous.map { pairs.contains($0 + " " + word) } == true ? 3 : 0) + (next.map { pairs.contains(word + " " + $0) } == true ? 3 : 0)
            }, isWord: { _ in true })
    }
}
