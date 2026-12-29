import Foundation
import Testing
@testable import DictationCore

@Suite struct SoundAlikeTests {
    @Test(arguments: [
        ("former", "formal"), ("RPA", "IPA"), ("start load", "sideload"), ("5 City", "FiveCity"), ("tree", "three"),
        ("den", "then"), ("live", "leave"), ("walk", "work"), ("heart", "hurt"), ("tank", "thank"), ("get hub", "GitHub"),
        ("a slip", "asleep"), ("vest", "best"),
    ])
    func misheardWordsSoundAlike(a: String, b: String) { #expect(SoundAlike.score(a, b) >= 0.7) }

    @Test(arguments: [("yes", "no"), ("car", "truck"), ("now", "later"), ("big", "small"), ("boss", "manager"), ("nice", "good")])
    func otherWordsDoNot(a: String, b: String) { #expect(SoundAlike.score(a, b) < 0.5) }
}

@Suite struct WordMatchTests {
    @Test(arguments: [
        ("I will be there at ten.", "i'll be there at 10"), ("We leave at three thirty.", "We leave at 3:30."),
        ("It costs fifty dollars.", "It costs $50."), ("I'm twenty five.", "I am 25"), ("OK, going to go.", "Okay gonna go"),
        ("Meet me at five p.m.", "Meet me at 5 PM"),
    ])
    func waysOfWritingDoNotCount(line: String, heard: String) {
        #expect(WordMatch(meant: line, heard: heard).mistakes == 0)
        #expect(WordMatch(meant: line, heard: heard).changes.isEmpty)
    }

    @Test func aMisheardWordIsFound() {
        let match = WordMatch(meant: "Make it formal before you send it.", heard: "Make it former before you send it")
        #expect(match.mistakes == 1)
        #expect(match.words == 7)
        #expect(match.changes == [.init(meant: "formal", heard: "former")])
        #expect(match.marks.filter { !$0.isRight }.map(\.word) == ["formal"])
    }

    @Test func twoWordsForOne() {
        let match = WordMatch(meant: "Sideload the IPA file.", heard: "Start load the RPA file.")
        #expect(match.changes == [.init(meant: "Sideload", heard: "Start load"), .init(meant: "IPA", heard: "RPA")])
        #expect(match.mistakes == 3)
    }

    /// The right words written another way are worth learning, but they weren't misheard.
    @Test func writtenApartIsNoMistake() {
        let match = WordMatch(meant: "Open FiveCity and sideload it", heard: "Open 5 City and side load it")
        #expect(match.mistakes == 0)
        #expect(match.changes == [.init(meant: "FiveCity", heard: "5 City"), .init(meant: "sideload", heard: "side load")])
    }

    @Test func missingAndExtraWords() {
        #expect(WordMatch(meant: "I want to call him", heard: "I want call him").mistakes == 1)
        #expect(WordMatch(meant: "I want to call him", heard: "I want to to call him").mistakes == 1)
        #expect(WordMatch(meant: "I want to call him", heard: "").mistakes == 5)
        #expect(WordMatch(meant: "I want to call him", heard: "").changes.isEmpty)
    }

    @Test func aLineInsideAnotherText() {
        let match = WordMatch(meant: "make it former please", heard: "Hello there. make it formal please and thanks", isInside: true)
        #expect(match.mistakes == 1)
        #expect(match.changes == [.init(meant: "former", heard: "formal")])
    }
}

@Suite struct VoiceMemoryTests {
    /// A few English words, and which ones go together.
    private let sense = WordSense(
        support: { word, previous, next in
            let pairs = ["my former", "former boss", "the tree", "tree is", "have three", "three cars", "is cold", "is called", "the load"]
            return pairs.reduce(0) { $0 + ($1 == "\(previous ?? "") \(word)" || $1 == "\(word) \(next ?? "")" ? 2 : 0) }
        }, isWord: { ["former", "formal", "tree", "three", "cold", "called", "good", "great", "start", "load"].contains($0) })

    private func taught(_ line: String, _ heard: String) -> VoiceMemory {
        var memory = VoiceMemory()
        memory.learn(line: line, heard: heard)
        return memory
    }

    @Test func oneLineIsEnough() {
        let memory = taught("Make it formal before you send it.", "Make it former before you send it.")
        #expect(memory.correct("Can you make it former for me?", sense: sense).text == "Can you make it formal for me?")
        #expect(memory.correct("Former.", sense: sense).text == "Formal.")
    }

    @Test func theSentenceDecides() {
        let memory = taught("Make it formal.", "Make it former.")
        #expect(memory.correct("I saw my former boss.", sense: sense).text == "I saw my former boss.")
        let numbers = taught("I need three more.", "I need tree more.")
        #expect(numbers.correct("I have tree cars.", sense: sense).text == "I have three cars.")
        #expect(numbers.correct("The tree is tall.", sense: sense).text == "The tree is tall.")
    }

    /// Where both could be right, the words stay and an AI gets to decide.
    @Test func doubtIsHandedOn() {
        let memory = taught("He called me.", "He cold me.")
        let result = memory.correct("It is cold", sense: sense)
        #expect(result.text == "It is cold")
        #expect(result.doubts == [.init(heard: "cold", meant: "called")])
    }

    @Test func severalWordsAndCapitals() {
        var memory = taught("Sideload the IPA file.", "Start load the RPA file.")
        memory.learn(line: "Open FiveCity now.", heard: "Open 5 City now.")
        #expect(memory.correct("Start load this RPA in 5 city, please.", sense: sense).text == "Sideload this IPA in FiveCity, please.")
        #expect(memory.correct("I will start. Load it now.", sense: sense).text == "I will start. Load it now.")
    }

    @Test func aWordThatComesOutRightIsTrustedAgain() {
        var memory = taught("Make it formal.", "Make it former.")
        for _ in 0..<6 { memory.learn(line: "The former one was good.", heard: "The former one was good.") }
        #expect(memory.correct("Make it former", sense: sense).text == "Make it former")
    }

    /// Which line was read first makes no difference.
    @Test func aLineReadEarlierCountsToo() {
        let right = Array(repeating: (line: "The former one was good.", heard: "The former one was good."), count: 6)
        let wrong = (line: "Make it formal.", heard: "Make it former.")
        for lines in [right + [wrong], [wrong] + right] {
            var memory = VoiceMemory()
            memory.learn(lines: lines)
            #expect(memory.correct("Make it former", sense: sense).text == "Make it former")
        }
    }

    /// Words put right on a hunch are named, so that changing them back can be learned from.
    @Test func likelyWordsAreNamed() {
        let sense = WordSense(support: { word, _, _ in word == "called" ? 4 : (word == "cold" ? 2 : 0) }, isWord: { _ in true })
        let result = taught("He called me.", "He cold me.").correct("It is cold.", sense: sense)
        #expect(result.text == "It is cold.")
        #expect(result.best == "It is called.")
        #expect(result.swapped.isEmpty)
        #expect(result.likely.map(\.meant) == ["called"])
    }

    @Test func aBadReadingTeachesNothing() {
        #expect(taught("Make it formal before you send it.", "What is on the television tonight then").mishearings.isEmpty)
        #expect(taught("I think they are in the car.", "I think there on a car.").mishearings.isEmpty)
    }

    // MARK: Corrections

    /// Next to the same word, once is enough. Elsewhere it is a question for the AI, until it happens again.
    @Test func aCorrectionCountsAtOnceNextToTheSameWord() {
        var memory = VoiceMemory()
        memory.learn(typed: "Please make it former for me.", now: "Please make it formal for me.")
        #expect(memory.correct("Make it former", sense: sense).text == "Make it formal")
        let elsewhere = memory.correct("Send a former answer", sense: sense)
        #expect(elsewhere.text == "Send a former answer")
        #expect(elsewhere.best == "Send a former answer")
        #expect(elsewhere.doubts == [.init(heard: "former", meant: "formal")])
        #expect(memory.correct("Ask my former boss", sense: sense).doubts.isEmpty)
        memory.learn(typed: "That is not former enough.", now: "That is not formal enough.")
        #expect(memory.correct("Send a former answer", sense: sense).text == "Send a formal answer")
        #expect(memory.correct("Ask my former boss", sense: sense).text == "Ask my former boss")
    }

    /// Put back once, the same words no longer settle it.
    @Test func aWrongSwapNextToTheSameWordsIsUnlearned() {
        var memory = VoiceMemory()
        memory.learn(typed: "Please make it former for me.", now: "Please make it formal for me.")
        let first = memory.correct("Make it former for me", sense: sense)
        #expect(first.text == "Make it formal for me")
        memory.learn(typed: first.text, now: "Make it former for me", swapped: first.swapped)
        #expect(memory.correct("Make it former for me", sense: sense).text == "Make it former for me")
    }

    /// What the app saved before it knew about the words next to it.
    @Test func olderFilesStillOpen() throws {
        let old = #"{"mishearings":[{"heard":"former","meant":"formal","times":2,"right":0,"isCertain":false}],"forgotten":[]}"#
        let memory = try JSONDecoder().decode(VoiceMemory.self, from: Data(old.utf8))
        #expect(memory.correct("Send a former answer", sense: sense).text == "Send a formal answer")
    }

    /// "Ellen" isn't a word this keyboard knows, so nothing else could have been meant.
    @Test func aNameCountsAtOnce() {
        var memory = VoiceMemory()
        memory.learn(typed: "I saw Kwaku at the shop.", now: "I saw Quaku at the shop.")
        #expect(memory.correct("Kwaku is here.", sense: sense).text == "Quaku is here.")
    }

    @Test(arguments: [
        ("See you on Monday at the shop", "See you on Sunday at the shop"), ("Bring five boxes to me", "Bring four boxes to me"),
        ("The car is at the shop", "The truck is at the shop"), ("I will go to the shop now", "Hello"),
        ("I can come to the shop", "I can't come to the shop"),
    ])
    func aChangeOfMindIsNotLearned(typed: String, now: String) {
        var memory = VoiceMemory()
        memory.learn(typed: typed, now: now)
        #expect(memory.mishearings.isEmpty)
    }

    @Test func puttingAWordBackCountsAgainstTheSwap() {
        var memory = taught("Make it formal.", "Make it former.")
        let first = memory.correct("Keep the former plan.", sense: sense)
        #expect(first.text == "Keep the formal plan.")
        memory.learn(typed: first.text, now: "Keep the former plan.", swapped: first.swapped)
        #expect(memory.mishearings.count == 1)
        #expect(memory.correct("Keep the former plan.", sense: sense).text == "Keep the former plan.")
    }

    /// More typed straight after the last word says nothing about how it was heard.
    @Test func typingOnTeachesNothing() {
        var memory = VoiceMemory()
        let typed = "Good evening, I am unable to attend the meeting tonight."
        memory.learn(typed: typed, now: typed + "k")
        memory.learn(typed: typed, now: typed + " ok see you")
        memory.learn(typed: "Meet me at the bridge", now: "Meet me at the bridges")
        #expect(memory.learned.map(\.id) == ["bridge > bridges"])
        memory.learn(typed: typed, now: "Good evening, I am unable to attend the meeting toni")
        memory.learn(typed: "We asked him", now: "We aske him", isWord: { $0 != "aske" })
        #expect(memory.learned.count == 1)
        memory.learn(typed: "We asked him", now: "We ask him", isWord: { $0 != "aske" })
        #expect(memory.learned.count == 2)
    }

    /// The app learned the pair and the keyboard sees it fail, each in a file of its own.
    @Test func theKeyboardCanOverruleTheApp() {
        let app = taught("Make it formal.", "Make it former.")
        let first = app.correct("Keep the former plan.", sense: sense)
        var keyboard = VoiceMemory()
        keyboard.learn(typed: first.text, now: "Keep the former plan.", swapped: first.swapped, known: app.mishearings)
        #expect(keyboard.learned.isEmpty)
        #expect(app.merged(with: keyboard).correct("Keep the former plan.", sense: sense).text == "Keep the former plan.")
        #expect(app.merged(with: keyboard).learned.count == 1)
    }

    @Test func forgettingLasts() {
        var memory = taught("Make it formal.", "Make it former.")
        memory.forget(memory.mishearings[0])
        memory.learn(line: "Make it formal.", heard: "Make it former.")
        #expect(memory.mishearings.isEmpty)
        #expect(taught("Make it formal.", "Make it former.").merged(with: memory).mishearings.isEmpty)
    }

    @Test func twoMemoriesAddUp() throws {
        var typed = VoiceMemory()
        typed.learn(typed: "Please make it former for me.", now: "Please make it formal for me.")
        let both = taught("Make it formal.", "Make it former.").merged(with: typed)
        #expect(both.mishearings.count == 1)
        #expect(both.mishearings[0].times == 2)
        #expect(both.mishearings[0].isCertain)
        #expect(try JSONDecoder().decode(VoiceMemory.self, from: JSONEncoder().encode(both)) == both)
    }
}
