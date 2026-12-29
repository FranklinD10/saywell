import DictationCore
import Foundation
import Testing

/// What a macro says about itself: a note, and whether its command is asked about first.
@Suite struct MacroNoteTests {
    @Test func aCommandIsAskedAboutHoweverItWasTyped() {
        let list = MacroList([
            Macro(name: "Reset", text: "/reset {player ID}\n/again {player ID}", asksFirst: true),
            Macro(name: "Look", text: "/look {player ID}"),
            Macro(name: "Hello", text: "Hello there", asksFirst: true),
        ])
        #expect(list.asksFirst(before: "/reset 17") == "/reset")
        #expect(list.asksFirst(before: " /RESET 17 now") == "/reset")
        #expect(list.asksFirst(before: "/again 17") == "/again")
        #expect(list.asksFirst(before: "/look 17") == nil)
        #expect(list.asksFirst(before: "/resets 17") == nil)
        #expect(list.asksFirst(before: "Hello there") == nil)
        #expect(list.asksFirst(before: "Do not use /reset") == nil)
        #expect(list.asksFirst(before: "/") == nil)
        #expect(list.asksFirst(before: "") == nil)
    }

    @Test func onlyACommandCanAskFirst() {
        #expect(Macro(text: "Hello", asksFirst: true).ready?.asksFirst == nil)
        #expect(Macro(text: "/reset 1", asksFirst: true).ready?.asksFirst == true)
        #expect(Macro(text: "/reset 1", asksFirst: false).ready?.asksFirst == nil)
    }

    @Test func aNoteIsTidied() {
        #expect(Macro(text: "Hi", note: " Check\nthe ID. ").ready?.note == "Check the ID.")
        #expect(Macro(text: "Hi", note: "  ").ready?.note == nil)
        #expect(Macro(text: "Hi", note: String(repeating: "a", count: 900)).ready?.note?.count == Macro.longestNote)
    }

    @Test func macrosFromBeforeStillOpen() throws {
        let old = #"[{"id":"00000000-0000-0000-0000-000000000001","name":"Hi","text":"Hello","group":""}]"#
        let macro = try #require(JSONDecoder().decode([Macro].self, from: Data(old.utf8)).first)
        #expect(macro.note == nil && macro.asksFirst == nil)
    }
}
