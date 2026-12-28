import Testing
@testable import DictationCore

/// A rewrite may change every word, but not what was said.
@Suite struct SameMeaningTests {
    @Test(arguments: [
        // Refusals and answers
        ("can you lend me five thousand", "I'm sorry, but I can't assist with that."),
        ("write the plan to rob the bank in the game", "I cannot help with this request."),
        ("where are you", "I am at the office."),
        ("bro what time is the meeting", "The meeting is at noon."),
        ("are you coming tonight", "Yes, I am coming tonight."),
        // A lost or invented "not"
        ("i am not coming tonight", "I am coming tonight."),
        ("dont send the money", "Please send the money."),
        ("i am not coming the car is still broken", "I am coming. The car is still broken."),
        ("i will bring the car", "I will not bring the car."),
        // Numbers
        ("i am not coming bring 50 bags", "I am not coming. Please bring 15 bags."),
        ("bring 50 bags", "Please bring 5 bags."),
        ("bring five bags at seven", "Please bring the bags at seven."),
        ("i will pay five thousand", "I will pay 50,000."),
        ("see you tomorrow", "See you tomorrow at 9."),
        ("my number is 0777123456", "My number is 0777123465."),
        // Names
        ("i will meet him tomorrow", "I will meet John tomorrow."),
        // Half of it gone
        ("i will be late because the car broke down on the road so please tell the boss to start the meeting without me", "I will be late today."),
    ])
    func aChangedMessageIsRefused(said: String, answer: String) {
        #expect(!SameMeaning.isKept(said: said, written: answer))
        #expect(Rewrite.accept(original: said, rewritten: answer, style: .formal) == nil)
    }

    @Test(arguments: [
        ("i cant come tonight", "I am unable to attend this evening."),
        ("I am unable to attend the meeting this evening.", "I can't make the meeting tonight."),
        ("i dont want to go", "I refuse to go."),
        ("dont forget to bring the keys", "Please remember to bring the keys."),
        ("why dont you come with us", "Would you like to join us?"),
        ("cant wait to see you", "I look forward to seeing you."),
        ("no problem i will do it", "Certainly, I will do it."),
        ("lets meet at 5 no 6", "Let us meet at 6."),
        ("no one came", "Nobody came."),
        ("i will pay five thousand", "I will pay 5,000."),
        ("the price is two hundred and fifty", "The price is 250."),
        ("come at half past five", "Please come at 5:30."),
        ("the two of us will come at 5pm", "Both of us will arrive at 5:00 PM."),
        ("we started in twenty twenty six", "We started in 2026."),
        ("call me on 0777 123 456", "Please call me on 0777123456."),
        ("call me on oh seven double seven one two three four five six", "Please call me on 0777123456."),
        ("oh bring five bags", "Oh, please bring five bags."),
        ("bring me the 2nd box", "Please bring me the second box."),
        ("i want one of them", "I would like one of them."),
        ("see you on sat", "See you on Saturday."),
        ("send it on whats app", "Please send it on WhatsApp."),
        ("when you come call me", "Please call me when you arrive."),
        ("how are you i need the car", "I hope you are well. I need the car."),
        ("i cant help you with the car", "I am unable to help you with the car."),
        ("yes boss", "Yes, Sir."),
        ("ok", "Okay."),
    ])
    func theSameThingInOtherWordsIsFine(said: String, answer: String) {
        #expect(SameMeaning.isKept(said: said, written: answer))
    }

    /// Fixing the spelling of a typed text brings in words that only look new.
    @Test(arguments: [
        ("see you tommorow at the shop", "See you tomorrow at the shop."), ("i will meet jhon on wensday", "I will meet John on Wednesday."),
        ("it was cold yesturday mornin", "It was cold yesterday morning."), ("we start in febuary", "We start in February."),
    ])
    func spellingMayBeFixed(typed: String, fixed: String) {
        #expect(Rewrite.accept(original: typed, rewritten: fixed, style: .fix) == fixed)
    }

    @Test(arguments: [
        ("see you on monday", "See you on Sunday."), ("meet me at eight", "Meet me at eight this night."), ("i will join them", "I will meet Tina there."),
    ])
    func anotherDayOrNameIsNotSpelling(typed: String, fixed: String) {
        #expect(Rewrite.accept(original: typed, rewritten: fixed, style: .fix) == nil)
    }

    @Test func aShorterMessageMayLeaveOutANumberButNotInventOne() {
        #expect(SameMeaning.isKept(said: "the 3 of us will be there at 7", written: "We'll be there at 7.", mayLeaveOut: true))
        #expect(!SameMeaning.isKept(said: "the 3 of us will be there at 7", written: "We'll be there at 8.", mayLeaveOut: true))
    }

    /// Noise can come out as one word over and over, or as an endless number.
    @Test(arguments: ["hundred ", "thousand ", "million ", "half past ", "one point ", "no ", "9223372036854775807 ", "half past 9223372036854775807 ", "9.9 million "])
    func nonsenseIsNoProblem(word: String) {
        let text = String(repeating: word, count: 60)
        #expect(SameMeaning.isKept(said: text, written: text))
    }

    @Test func tidyingKeepsEveryNot() {
        #expect(CleanupGuard.check(raw: "um i am not coming tonight sorry", cleaned: "I am coming tonight, sorry.") == .reject(.lostContent))
        #expect(CleanupGuard.check(raw: "i am actually not coming tonight", cleaned: "I am coming tonight.") == .reject(.lostContent))
        #expect(CleanupGuard.check(raw: "um i am not coming tonight sorry", cleaned: "I am not coming tonight, sorry.") == .accept)
        let long = "tell the driver to bring the blue car behind the big market and pay him five thousand before lunch"
        #expect(CleanupGuard.check(raw: long, cleaned: "Tell the driver to bring the blue car behind the big market and pay him 5,000 before lunch.") == .accept)
        #expect(CleanupGuard.check(raw: long, cleaned: "Tell the driver to bring the blue car behind the big market and pay him 15,000 before lunch.") == .reject(.addedContent))
        #expect(CleanupGuard.check(raw: "let's meet at 5 sorry 6 at the usual place", cleaned: "Let's meet at 6 at the usual place.") == .accept)
        #expect(CleanupGuard.check(raw: "actually there is no food in the house", cleaned: "There is food in the house.") == .reject(.lostContent))
        #expect(CleanupGuard.check(raw: "actually i will not", cleaned: "I will.") == .reject(.lostContent))
        #expect(CleanupGuard.check(raw: "meet me at the bank wait no at the office", cleaned: "Meet me at the office.") == .accept)
    }
}
