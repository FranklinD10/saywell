import Foundation
import Testing
@testable import DictationCore

@Suite struct AnswerBookTests {
    private let question = AnswerBook.Question(instructions: "formal", prompt: "hey")

    @Test func aKnownAnswerIsNotAskedAgain() async throws {
        let book = AnswerBook()
        let asked = Collector<String>()
        for _ in 0..<3 {
            let answer = try await book.answer(question) {
                asked.add("hey")
                return "Good evening."
            }
            #expect(answer == "Good evening.")
        }
        #expect(asked.values.count == 1)
        // Another tone, and another text, are other questions.
        _ = try await book.answer(.init(instructions: "casual", prompt: "hey")) { asked.add("casual"); return "Hi!" }
        _ = try await book.answer(.init(instructions: "formal", prompt: "hey you")) { asked.add("you"); return "Good evening to you." }
        #expect(asked.values == ["hey", "casual", "you"])
        book.forget()
        _ = try await book.answer(question) { asked.add("again"); return "Good evening." }
        #expect(asked.values.last == "again")
    }

    @Test func anAnswerOnItsWayIsWaitedFor() async throws {
        let book = AnswerBook()
        let asked = Collector<Int>()
        let started = Date.now
        let early = Task { [question] in
            try await book.answer(question) {
                asked.add(1)
                try await Task.sleep(for: .milliseconds(400))
                return "early"
            }
        }
        while asked.values.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        try await Task.sleep(for: .milliseconds(200))
        let late = try await book.answer(question) { asked.add(2); return "late" }
        #expect(late == "early")
        #expect(try await early.value == "early")
        #expect(asked.values == [1])
        #expect(Date.now.timeIntervalSince(started) < 5)
    }

    @Test func whoAskedFirstCanLeave() async throws {
        let book = AnswerBook()
        let asked = Collector<Int>()
        @Sendable func slow() async throws -> String {
            asked.add(1)
            try await Task.sleep(for: .milliseconds(300))
            return "answer"
        }
        let first = Task { [question] in try await book.answer(question) { try await slow() } }
        while asked.values.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        let second = Task { [question] in try await book.answer(question) { try await slow() } }
        try await Task.sleep(for: .milliseconds(100))
        first.cancel()
        await #expect(throws: CancellationError.self) { try await first.value }
        // The one who still waits gets it.
        #expect(try await second.value == "answer")
        #expect(asked.values == [1])
    }

    @Test func leavingIsQuickAndStopsTheWork() async throws {
        let book = AnswerBook()
        let seen = Collector<String>()
        let only = Task { [question] in
            try await book.answer(question) {
                seen.add("asked")
                do { try await Task.sleep(for: .seconds(30)) } catch { seen.add("stopped") }
                // Like an AI that hands over what it has when it is cut short.
                return "half an ans"
            }
        }
        while seen.values.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        let left = Date.now
        only.cancel()
        await #expect(throws: CancellationError.self) { try await only.value }
        #expect(Date.now.timeIntervalSince(left) < 5)
        for _ in 0..<200 where seen.values.count < 2 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(seen.values == ["asked", "stopped"])
        // Half an answer is never kept.
        #expect(try await book.answer(question) { "whole answer" } == "whole answer")
    }

    @Test func calledOffBeforeItAsked() async throws {
        let book = AnswerBook()
        for _ in 0..<50 {
            let task = Task { [question] in
                try await book.answer(question) {
                    try await Task.sleep(for: .seconds(30))
                    return "never"
                }
            }
            task.cancel()
            await #expect(throws: CancellationError.self) { try await task.value }
        }
    }

    @Test func whatWentWrongIsAskedAgain() async throws {
        let book = AnswerBook()
        await #expect(throws: FakeFailure.self) { try await book.answer(question) { throw FakeFailure() } }
        #expect(try await book.answer(question) { "now it works" } == "now it works")
    }

    @Test func onlyTheLastOnesAreKept() async throws {
        let book = AnswerBook(most: 2)
        let asked = Collector<String>()
        @Sendable func ask(_ text: String) async throws {
            _ = try await book.answer(.init(instructions: "", prompt: text)) { asked.add(text); return text }
        }
        for text in ["one", "two", "three", "three", "two", "one"] { try await ask(text) }
        #expect(asked.values == ["one", "two", "three", "one"])
    }
}

@Suite struct LiveWordsTests {
    @Test(arguments: [
        ("hey i can't come tonight", "Hey i can't come tonight."),
        ("Hey I can't come tonight", "Hey, I can't come tonight."),
        ("Hey I can’t come tonight", "Hey, I can't come tonight."),
        ("I am late start without me", "I am late. Start without me."),
        ("Meet me at 5.", "Meet me at 5"),
        ("Are you coming?", "Are you coming?"),
        ("", ""),
    ])
    func sameWords(early: String, final: String) {
        #expect(LiveWords.isSame(early, final))
        #expect(LiveWords.isSame(final, early))
    }

    @Test(arguments: [
        ("You are coming tonight", "You are coming tonight?"),
        ("Hey I can come tonight", "Hey, I can't come tonight."),
        ("Bring the car", "Bring the car to the garage."),
        ("I will ask mark", "I will ask Mark."),
        ("Meet me at 5", "Meet me at five."),
        ("Stop", "Stop!"),
        ("", "Hey."),
    ])
    func otherWords(early: String, final: String) {
        #expect(!LiveWords.isSame(early, final))
        #expect(!LiveWords.isSame(final, early))
    }
}
