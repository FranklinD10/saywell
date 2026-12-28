import Foundation
import Testing
@testable import DictationCore

@Suite struct OwnToneTests {
    private let police = OwnTone(name: "In character", how: "Like a calm police officer. Call the other person sir or ma'am.")
    private let radio = OwnTone(name: "Radio", how: "Very short, and over at the end.", said: "i am here", written: "I'm here. Over.")

    @Test func needsANameAndADescription() {
        #expect(OwnTone(name: "", how: "Strict").ready == nil)
        #expect(OwnTone(name: "Boss", how: " \n").ready == nil)
        let tone = OwnTone(name: "  A very long name for a tone ", how: "Strict.\nShort.", said: "x", written: "").ready
        #expect(tone?.name == "A very long name")
        #expect(tone?.how == "Strict. Short.")
        #expect(OwnTone.ideas.allSatisfy { $0.ready == $0 })
    }

    @Test func theModelIsToldWhatTheUserWrote() {
        let told = Rewrite.instructions(for: .own(radio))
        #expect(told.contains("Very short, and over at the end."))
        #expect(told.contains("i am here") && told.contains("I'm here. Over."))
        #expect(!Rewrite.instructions(for: .formal).contains("tone below"))
    }

    /// What the tone asks for may be added, and nothing else.
    @Test(arguments: [
        ("get out of the car", "Sir, step out of the car."), ("where are you going", "Where are you going, ma'am?"), ("i need to see your papers", "I need to see your papers, sir."),
    ])
    func addsWhatTheToneAsksFor(said: String, answer: String) {
        #expect(Rewrite.acceptTone(original: said, rewritten: answer, style: .own(police)) == answer)
    }

    @Test(arguments: [
        ("get out of the car", "Officer [Name] here. Get out of the car."), ("i can not let you go", "I can let you go, sir."), ("pay five hundred", "Pay 1,500, sir."),
        ("where is the car", "The car is in the garage, sir."), ("tell john to come", "Tell Peter to come, sir."), ("get out of the car", "I'm sorry, but I can't assist with that."),
    ])
    func keepsWhatWasSaid(said: String, answer: String) {
        #expect(Rewrite.acceptTone(original: said, rewritten: answer, style: .own(police)) == nil)
    }

    @Test func theExampleShowsWhatMayBeAdded() {
        #expect(Rewrite.acceptTone(original: "we are at the bank now", rewritten: "At the bank. Over.", style: .own(radio)) == "At the bank. Over.")
        #expect(Rewrite.acceptTone(original: "Radio check", rewritten: "Radio check", style: .own(radio)) == "Radio check")
    }

    /// The price, the time and the name in the example are about something else.
    @Test func theExampleIsNotMixedIn() {
        let business = OwnTone.ideas[2]
        #expect(Rewrite.acceptTone(original: "i can sell you the bike", rewritten: "I can let you have the bike. It's a good deal.", style: .own(business)) != nil)
        #expect(Rewrite.acceptTone(original: "i can sell you the bike", rewritten: "I can let you have the bike for five thousand. It's a good deal.", style: .own(business)) == nil)
        #expect(Rewrite.acceptTone(original: "i can sell you the bike", rewritten: "I can let you have the bike for 5,000.", style: .own(business)) == nil)
        let chief = OwnTone(name: "Yes chief", how: "Like a soldier, 24/7 on duty.", said: "marcus the car will be ready tomorrow", written: "Marcus, the car will be ready tomorrow, Chief.")
        #expect(Rewrite.acceptTone(original: "the bike is ready", rewritten: "The bike is ready, Chief.", style: .own(chief)) == "The bike is ready, Chief.")
        #expect(Rewrite.acceptTone(original: "the bike is ready", rewritten: "The bike is ready, Marcus.", style: .own(chief)) == nil)
        #expect(Rewrite.acceptTone(original: "the bike is ready", rewritten: "The bike will be ready tomorrow, Chief.", style: .own(chief)) == nil)
        #expect(Rewrite.acceptTone(original: "i am here", rewritten: "I am here 24/7, Chief.", style: .own(chief)) == "I am here 24/7, Chief.")
    }

    @Test func aPickIsRemembered() {
        let tone = Tone.own(radio)
        #expect(Tone(key: tone.key, own: [police, radio]) == tone)
        #expect(Tone(key: tone.key, own: [police]) == nil)
        #expect(Tone.allCases.allSatisfy { Tone(key: $0.key, own: []) == $0 })
        #expect(tone.title == "Radio" && tone.working == "Changing it to Radio" && Tone.formal.working == "Making it formal")
    }

    @Test func theKeyboardReadsWhatTheAppWrote() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let link = KeyboardLink(directory: folder)
        #expect(link.readTones().isEmpty)
        try link.writeTones([police, radio])
        #expect(link.readTones() == [police, radio])
    }

    @Test func secondThoughtsAreAdded() {
        #expect(OneLine.joined("i cant come tonight", "tell the others") == "i cant come tonight. tell the others")
        #expect(OneLine.joined("I can't come tonight. ", " Tell the others.") == "I can't come tonight. Tell the others.")
        #expect(OneLine.joined("", "hello") == "hello" && OneLine.joined("hello", " ") == "hello")
        #expect(OneLine.flatten("one\u{2028}two\tthree\r\nfour\u{85}five") == "one two three four five")
    }
}
