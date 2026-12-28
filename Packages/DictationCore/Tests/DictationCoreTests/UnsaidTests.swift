import Testing
@testable import DictationCore

/// Whatever the speaker didn't say must never be typed: people send the text straight away.
@Suite struct UnsaidTests {
    @Test(arguments: [
        ("hey i cant come to the meeting tonight sorry",
            "Dear [Recipient's Name],\n\nI am sorry, but I am unable to attend the meeting tonight.\n\nBest regards,\n[Your Name]",
            "Hello,\n\nI am sorry, but I am unable to attend the meeting tonight."),
        ("i cant come to the meeting tonight",
            "Dear [Recipient's Name],\n\nI am unable to attend the meeting tonight.\n\nBest regards,\n[Your Name]",
            "I am unable to attend the meeting tonight."),
        ("i cant come tonight", "Dear Sir or Madam, I am unable to attend this evening. Sincerely, [Your Full Name]",
            "I am unable to attend this evening."),
        ("send me the car", "Hello [Name], could you please send me the car? Thank you.", "Could you please send me the car?"),
        ("good evening i need help", "Good evening [Name],\n\nI need assistance.\n\nThank you,\n[Your Name]\n[Your Position]",
            "Good evening,\n\nI need assistance."),
        ("where are you", "I hope this message finds you well. Where are you?\n\nWarm regards,\nYour Name", "Where are you?"),
        ("bring the money tomorrow",
            "Subject: Payment\n\nPlease bring the money tomorrow. Thank you for your understanding. I look forward to hearing from you.\n\nKind regards,\n{name}",
            "Please bring the money tomorrow."),
        ("the car is ready", "The car is ready. Please let me know if you have any questions.", "The car is ready."),
        ("thanks for the ride", "Thank you for the ride, [Name].", "Thank you for the ride."),
        ("thanks bro the car is good", "The car is good. Thank you,\n[Your Name]", "The car is good. Thank you."),
        ("i cant come tonight", "Good evening, sir. I cannot come tonight.", "I cannot come tonight."),
        ("i am unable to attend the meeting", "Hey guys, I can't make the meeting.", "I can't make the meeting."),
        ("morning everyone the car is ready", "Good morning, everyone. The car is ready.", "Good morning, everyone. The car is ready."),
        ("sir the car is ready", "Good evening, sir. The car is ready.", "Sir. The car is ready."),
        ("i will see the boss tomorrow", "I will see the boss tomorrow. I look forward to hearing from you.", "I will see the boss tomorrow."),
    ])
    func whatWasNotSaidIsTakenOut(said: String, answer: String, wanted: String) {
        #expect(Unsaid.strip(answer, original: said) == wanted)
        #expect(Rewrite.accept(original: said, rewritten: answer, style: .formal) == wanted)
    }

    /// A blank in the middle of a sentence can't be taken out, so the answer isn't used at all.
    @Test(arguments: [
        "I will arrive at [time].", "I will meet [Name] tomorrow.", "Please call me on ____.", "I will come on {date}.",
        "My name is Your Name and I will be late.", "I will be there at XX.",
    ])
    func aBlankInsideTheMessageIsRefused(answer: String) {
        #expect(Unsaid.strip(answer, original: "i will be late") == nil)
        #expect(Rewrite.acceptTone(original: "i will be late", rewritten: answer, style: .formal) == nil)
    }

    @Test(arguments: [
        ("hey can you send it", "Hello, could you send it?"),
        ("good morning everyone the shop is open", "Good morning everyone, the shop is open."),
        ("hello john are you there", "Hello John, are you there?"),
        ("thank you john", "Thank you, John."),
        ("who are you", "May I ask your name?"),
        ("give my regards to your mother", "Please give my regards to your mother."),
        ("take care", "Take care."),
        ("i hope you are well where are you", "I hope you are well. Where are you?"),
        ("let me know if you have any questions", "Please let me know if you have any questions."),
        ("best driver in the city", "The best driver in the city."),
        ("write [name] on the box", "Please write [name] on the box."),
        ("i have 2 cars", "I have two cars <3"),
        ("hey sure", "Hello, Certainly."),
        ("thanks see you tomorrow", "Thank you. Goodbye."),
        ("ok thanks man", "Got it. Cheers!"),
        ("the food is ready cant wait to see you", "The food is ready. I look forward to seeing you."),
        ("the car is outside call me if there is any problem",
            "The car is outside. Please do not hesitate to call me if there is any problem."),
        ("im on my way please be patient", "I am on my way. Thank you for your patience."),
        ("hello how are you i need the car", "Hello, I hope you are well. I need the car."),
    ])
    func whatWasSaidStays(said: String, answer: String) {
        #expect(Unsaid.strip(answer, original: said) == answer)
    }

    /// The closing holds something of the message, so it can't just be cut off.
    @Test func aClosingWithTheMessageInItIsRefused() {
        #expect(Unsaid.strip("The shop is open. I look forward to the delivery of the boxes.", original: "the shop is open i want the boxes") == nil)
    }

    @Test func aLoneGreetingEndsProperly() {
        #expect(Unsaid.strip("Hello [Name],", original: "hey") == "Hello.")
        #expect(Unsaid.strip("[Your Name]", original: "i am late") == nil)
    }

    @Test func tidyingNeverAddsABlankEither() {
        let said = "tell them I will bring the big truck to the warehouse in the morning with the boxes for the market"
        #expect(CleanupGuard.check(raw: said, cleaned: "Tell them I will bring the big truck to the warehouse in the morning with the boxes for the market, [Name].") == .reject(.addedContent))
    }

    @Test func theInstructionsAskForNothingExtra() {
        for style in Rewrite.Style.allCases {
            let instructions = Rewrite.instructions(for: style)
            #expect(instructions.contains("Add nothing"))
            // Small models copy what they are shown, so no blank may appear here.
            #expect(!Unsaid.hasBlank(instructions.replacingOccurrences(of: "<text>", with: "").replacingOccurrences(of: "</text>", with: ""), original: ""))
        }
    }
}
