import Testing
@testable import DictationCore

@Suite struct DraftTests {
    @Test func moreWordsMakeEveryToneNew() {
        var first = Draft(raw: "I am late", clean: "I am late.", tone: .formal, text: "I will be late.")
        first.made[Tone.formal.key] = first.text
        #expect(first.adding(Draft(raw: "sorry", clean: "Sorry.", text: "Sorry.")).made.isEmpty)
    }

    @Test func theArrowGoesBackStepByStep() {
        var draft = Draft(raw: "um i am late", said: "um i am late make it formal", clean: "I am late", tone: .formal, text: "I am running late.")
        #expect(draft.exactWords == "um i am late")
        draft.text = "um i am late"
        #expect(draft.exactWords == "um i am late make it formal")
        draft.text = "um i am late make it formal"
        #expect(draft.exactWords == "um i am late")
        #expect(Draft(raw: "i am late", clean: "I am late", text: "i am late").exactWords == nil)
    }

    @Test func moreCanBeSaid() {
        let first = Draft(raw: "i cant come", clean: "I can't come", tone: .formal, text: "I am unable to come.")
        let more = Draft(raw: "tell john", said: "tell john make it shorter", clean: "Tell John", isTidied: false, tone: .shorter, text: "Tell John.")
        let both = first.adding(more)
        #expect(both.raw == "i cant come. tell john" && both.said == "i cant come. tell john make it shorter")
        #expect(both.clean == "I can't come. Tell John" && both.text == "I am unable to come. Tell John.")
        #expect(!both.isTidied && both.tone == .formal)
    }
}
