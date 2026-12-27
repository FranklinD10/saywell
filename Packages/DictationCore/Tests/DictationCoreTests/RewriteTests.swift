import Testing
@testable import DictationCore

@Suite struct RewriteTests {
    @Test func everyStyleHasItsOwnInstructions() {
        let all = Rewrite.Style.allCases.map { Rewrite.instructions(for: $0) }
        #expect(Set(all).count == Rewrite.Style.allCases.count)
        #expect(Rewrite.instructions(for: .fix).contains("spelling"))
    }

    @Test func theTextIsWrapped() {
        #expect(Rewrite.user("hi there") == "<text>\nhi there\n</text>")
    }

    @Test func goodRewritesAreAccepted() {
        #expect(Rewrite.accept(original: "i cant come tmrw sorry", rewritten: "I can't come tomorrow, sorry.", style: .fix)
            == "I can't come tomorrow, sorry.")
        #expect(Rewrite.accept(original: "hey can u send it", rewritten: "<text>\nHi, could you send it?\n</text>", style: .formal)
            == "Hi, could you send it?")
    }

    @Test func chattyOrRunawayAnswersAreRefused() {
        #expect(Rewrite.accept(original: "see you soon", rewritten: "", style: .fix) == nil)
        #expect(Rewrite.accept(original: "see you soon", rewritten: "Sure! Here's the rewritten text: See you soon.", style: .fix) == nil)
        #expect(Rewrite.accept(original: "ok", rewritten: String(repeating: "word ", count: 60), style: .formal) == nil)
    }

    @Test(arguments: [
        "Here's a more formal version: I will be late.", "Certainly! Here is the text: I will be late.",
        "Rewritten: I will be late.", "I've made it more polite: I will be late.", "Sure! Here it is: I will be late.",
    ])
    func talkAboutTheJobIsRefused(answer: String) {
        #expect(Rewrite.accept(original: "ill be late", rewritten: answer, style: .formal) == nil)
    }

    /// The same openings are fine when they are the message.
    @Test(arguments: [
        ("heres my address 12 main street", "Here is my address: 12 Main Street."),
        ("i have been waiting for an hour", "I've been waiting for an hour!"),
        ("yes see you there", "Sure, see you there!"),
        ("sure here is the file", "Certainly, here is the file."),
        ("here is the new version of the app", "Here is the latest version of the application."),
        ("ok i will do it", "Okay, I will do it."),
    ])
    func peopleOpenWithThoseWordsToo(said: String, answer: String) {
        #expect(Rewrite.accept(original: said, rewritten: answer, style: .formal) == answer)
    }

    @Test func shorterMustBeShorter() {
        #expect(Rewrite.accept(original: "I just wanted to say thanks so much", rewritten: "I just wanted to say thanks so much!", style: .shorter) == nil)
        #expect(Rewrite.accept(original: "I just wanted to say thanks so much", rewritten: "Thanks so much!", style: .shorter) == "Thanks so much!")
    }

    @Test func unchangedTextIsRefused() {
        #expect(Rewrite.accept(original: "Fine.", rewritten: "Fine.", style: .fix) == nil)
    }
}
