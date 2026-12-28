import Testing
@testable import DictationCore

@Suite struct SpokenCommandTests {
    @Test(arguments: [
        ("i cant come to the meeting tonight make it formal", "i cant come to the meeting tonight", Tone.formal),
        ("I can't come tonight. Make it formal.", "I can't come tonight.", .formal),
        ("I can't come tonight, make it formal please", "I can't come tonight", .formal),
        ("tell him i need the money and make it sound more formal", "tell him i need the money", .formal),
        ("bring the car. Please make this message formal.", "bring the car.", .formal),
        // What this accent makes of it.
        ("i am on my way make it former", "i am on my way", .formal),
        ("I am on my way. Make it formally.", "I am on my way.", .formal),
        ("i will be late make it causal", "i will be late", .casual),
        ("where are you make it less formal", "where are you", .casual),
        ("i will be there in ten minutes because of the traffic make it shorter", "i will be there in ten minutes because of the traffic", .shorter),
        ("where are you guys formalize it", "where are you guys", .formal),
        ("i am coming make it casual. no make it formal", "i am coming", .formal),
        ("the car is dirty say well clean it up", "the car is dirty", .clean),
        ("We meet at 5. Saywell, make it short.", "We meet at 5.", .shorter),
        ("bring the car saywell formal", "bring the car", .formal),
        ("i will call you make it formal", "i will call you", .formal),
        ("come and get me make it casual", "come and get me", .casual),
        ("i am coming make it casual no wait make it shorter", "i am coming", .shorter),
        ("i said no make it formal", "i said no", .formal),
        ("tell him i am not coming but make it casual", "tell him i am not coming", .casual),
        ("that is all make it formal", "that is all", .formal),
    ])
    func atTheEnd(heard: String, rest: String, tone: Tone) {
        #expect(SpokenCommand.find(in: heard) == SpokenCommand(order: .tone(tone), rest: rest))
    }

    @Test(arguments: [
        ("make it formal", Tone.formal), ("Make it formal.", .formal), ("um make it formal", .formal), ("no make it casual", .casual), ("Make it short.", .shorter),
        ("Shorten it", .shorter), ("make it clean", .clean), ("In a formal tone, please.", .formal), ("Okay, now make it a little bit more casual for me", .casual),
        ("In a formal way", .formal), ("a shorter version please", .shorter), ("Saywell, the short one", .shorter),
    ])
    func onItsOwn(heard: String, tone: Tone) {
        #expect(SpokenCommand.find(in: heard) == SpokenCommand(order: .tone(tone), rest: ""))
    }

    /// All of these are messages, and losing the end of one would be worse than typing a command.
    @Test(arguments: [
        "we need to make it formal", "please help me make it shorter", "can you make it casual", "don't make it formal", "the car is dirty clean it up",
        "Clean it up.", "The meeting is at five. Make it short.", "i will make it", "make it five thousand", "make it two", "can you make it tonight", "he was formal",
        "i hope you make it", "make it work", "make it warm", "make it firm", "it was a formal party", "the dress code is casual", "formal", "Casual.", "never mind",
        "forget it", "delete that", "cancel it", "you can scratch that", "those were my exact words", "tell them how to make it formal", "say it", "write it down",
        "i hope you make it formal", "you make it formal", "tell him make it formal", "please make it for me", "make it formula one",
        "turn it off", "put it in the car", "change it", "make this quick", "you say well done to him", "let's make it official", "", "   ", "!",
        "The short one.", "the formal one", "A casual one.", "The short way.", "the short version", "The clean version.", "a short message", "in the short one",
        "We should probably make it formal", "I will definitely make it shorter", "that would really make it casual", "Probably make it formal", "you better make it formal",
        "She said make it casual", "he says make it formal", "maybe make it casual", "we can only make it formal", "make it female", "make it cozy",
    ])
    func messagesStayWhole(heard: String) {
        #expect(SpokenCommand.find(in: heard) == nil)
    }

    @Test func wordsAsSaidAndThrownAway() {
        #expect(SpokenCommand.find(in: "tell him i said no use my exact words") == .init(order: .exactWords, rest: "tell him i said no"))
        #expect(SpokenCommand.find(in: "My exact words") == .init(order: .exactWords, rest: ""))
        #expect(SpokenCommand.find(in: "Scratch that.") == .init(order: .scratch, rest: ""))
        #expect(SpokenCommand.find(in: "tell him i am coming. scratch that") == .init(order: .scratch, rest: "tell him i am coming."))
        #expect(SpokenCommand.find(in: "saywell cancel that") == .init(order: .scratch, rest: ""))
    }

    @Test func tonesOfYourOwnByName() {
        let boss = OwnTone(name: "My Boss", how: "Strict"), radio = OwnTone(name: "Radio", how: "Short")
        func find(_ heard: String) -> SpokenCommand? { SpokenCommand.find(in: heard, own: [boss, radio]) }
        #expect(find("come here now make it my boss") == .init(order: .tone(.own(boss)), rest: "come here"))
        #expect(find("i am at the garage make it sound like radio") == .init(order: .tone(.own(radio)), rest: "i am at the garage"))
        #expect(find("i am at the garage. make it radios") == .init(order: .tone(.own(radio)), rest: "i am at the garage."))
        #expect(find("In my radio voice") == .init(order: .tone(.own(radio)), rest: ""))
        #expect(find("turn on the radio") == nil)
        #expect(find("my boss is here") == nil)
        // They sound like "radio", and are ordinary words.
        #expect(["I am coming for the car, make it ready.", "make it ready", "make it red", "put it in the road"].allSatisfy { find($0) == nil })
        let character = OwnTone(name: "In character", how: "Like a policeman")
        #expect(SpokenCommand.find(in: "come here make it in characters", own: [character]) == .init(order: .tone(.own(character)), rest: "come here"))
        #expect(SpokenCommand.find(in: "come here make it radio") == nil)
    }

    /// The full stop that comes in last can tell a command from the message.
    @Test func aHeadStartOnOtherWordsIsNotUsed() {
        func understood(_ raw: String) -> Understood { Understood(raw, voice: VoiceMemory(), sense: WordSense(support: { _, _, _ in 0 }, isWord: { _ in true })) }
        for (live, final) in [("Tell them I can't make it formal", "Tell them I can't. Make it formal."), ("Come if you can make it casual", "Come if you can. Make it casual.")] {
            #expect(LiveWords.isSame(live, final))
            #expect(understood(live).command == nil && understood(final).command != nil)
            #expect(!understood(live).isSame(as: understood(final)))
        }
        #expect(understood("I can't come tonight make it formal").isSame(as: understood("I can't come tonight. Make it formal.")))
        #expect(understood("I can't come tonight").isSame(as: understood("I can't come tonight.")))
        #expect(!understood("I can't come tonight make it formal").isSame(as: understood("I can't come tonight make it casual")))
        #expect(understood("I can't come tonight. Make it formal.").all.text == "I can't come tonight. Make it formal.")
    }
}
