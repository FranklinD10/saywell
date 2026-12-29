import Foundation
import Testing

@testable import DictationCore

@Suite struct BoxTextTests {
    private func command() -> BoxText {
        var box = BoxText()
        box.put(Macro(name: "Mute", text: "/mute {player ID} {minutes: 30 | 60} {reason: spam | insults}"))
        return box
    }

    @Test func writesAndDeletesAtTheCursor() {
        var box = BoxText("Hello wrld")
        box.move(by: -3)
        box.insert("o")
        #expect(box.text == "Hello world")
        #expect(box.before == "Hello wo")
        box.deleteBackward()
        #expect(box.text == "Hello wrld")
        box.move(by: 99)
        #expect(box.after.isEmpty)
        box.move(by: -99)
        box.deleteBackward()
        #expect(box.text == "Hello wrld")
    }

    @Test func selectsAndReplaces() {
        var box = BoxText("Player 12 left")
        box.selectWord(at: 8)
        #expect(box.selected == "12")
        #expect(box.selection == 7..<9)
        box.insert("345")
        #expect(box.text == "Player 345 left")
        box.select(6, 0)
        #expect(box.selected == "Player")
        box.move(by: 1)
        #expect(box.before == "Player")
        box.selectAll()
        box.deleteBackward()
        #expect(box.isEmpty)
    }

    @Test func saidWordsStandApartFromTheOnesAroundThem() {
        var box = BoxText("Hello world")
        box.select(6, 6)
        let first = box.insertWords("big")
        #expect(first == "big")
        #expect(box.text == "Hello big world")
        #expect(box.before == "Hello big")
        let second = box.insertWords("bad")
        #expect(second == " bad")
        #expect(box.text == "Hello big bad world")
        box.select(0, 5)
        _ = box.insertWords("Bye")
        #expect(box.text == "Bye big bad world")
    }

    @Test(arguments: [("/ban {player ID} {days}d", "/ban 3 3d"), ("/tp {x},{y}", "/tp 3,3"), ("/msg #{player ID}", "/msg #3")])
    func aSaidAnswerFitsWhereItsBlankWas(macro: String, sent: String) {
        var box = BoxText()
        box.put(Macro(text: macro))
        while box.selectedBlank != nil {
            _ = box.insertWords("3")
            _ = box.goToNextBlank()
        }
        #expect(box.text == sent)
    }

    @Test func saidWordsBelongToTheSignBeforeThem() {
        var (command, message) = (BoxText("/"), BoxText("Ask @"))
        _ = command.insertWords("help")
        _ = message.insertWords("sam")
        #expect(command.text == "/help")
        #expect(message.text == "Ask @sam")
        _ = command.insertWords("17")
        #expect(command.text == "/help 17")
    }

    @Test func commandsGoOutOneAtATime() {
        var box = BoxText("/cuff 5\n\n /drag 5 \n")
        let first = box.takeMessage(byLine: true)
        #expect(first == "/cuff 5")
        #expect(box.text == "/drag 5")
        let second = box.takeMessage(byLine: true)
        #expect(second == "/drag 5")
        #expect(box.isEmpty)
        var message = BoxText(" Hi\nthere ")
        let whole = message.takeMessage(byLine: true)
        #expect(whole == "Hi\nthere")
        #expect(message.isEmpty)
        var together = BoxText("/a\n/b")
        let both = together.takeMessage(byLine: false)
        #expect(both == "/a\n/b")
    }

    @Test func aDoubleTapBesideAWordSelectsTheWord() {
        var box = BoxText("a , b")
        box.selectWord(at: 1)
        #expect(box.selected == "a")
        box.selectWord(at: 2)
        #expect(box.selected == ",")
        box.selectWord(at: 5)
        #expect(box.selected == "b")
    }

    @Test func neverSplitsACharacter() {
        var box = BoxText("a👍🏾b")
        #expect(box.text.utf16.count == 6)
        box.select(2, 2)
        #expect(box.before == "a👍🏾")
        box.move(by: -1)
        #expect(box.before == "a")
        box.move(by: 1)
        box.deleteBackward()
        #expect(box.text == "ab")
    }

    @Test func fillsInACommandFromBlankToBlank() {
        var box = command()
        #expect(box.text == "/mute {player ID} {minutes} {reason}")
        #expect(box.isCommand)
        #expect(box.selectedBlank?.name == "player ID")
        #expect(box.selectedBlank?.wantsNumber == true)
        box.insert("1")
        box.insert("7")
        #expect(box.blanks.map(\.name) == ["minutes", "reason"])
        let result1 = box.goToNextBlank()
        #expect(result1)
        #expect(box.selectedBlank?.answers == ["30", "60"])
        box.answer("60")
        #expect(box.selectedBlank?.name == "reason")
        #expect(box.selectedBlank?.wantsNumber == false)
        box.answer("spam")
        #expect(box.blanks.isEmpty)
        #expect(box.text == "/mute 17 60 spam")
        #expect(box.after.isEmpty)
        let result2 = box.takeAnswers()
        #expect(result2.map(\.text) == ["17", "60", "spam"])
        let result3 = box.takeAnswers()
        #expect(result3.isEmpty)
        let result4 = box.goToNextBlank()
        #expect(!result4)
    }

    @Test func skipsABlankAndComesBack() {
        var box = command()
        box.goToNextBlank()
        box.answer("30")
        box.goToNextBlank()
        #expect(box.selectedBlank?.name == "player ID")
        let result5 = box.takeAnswers()
        #expect(result5.map(\.name) == ["minutes"])
    }

    @Test func theCursorTreatsABlankAsOneThing() {
        var box = command()
        box.select(9, 9)
        #expect(box.selectedBlank?.name == "player ID")
        box.move(by: -1)
        #expect(box.before == "/mute ")
        box.move(by: 1)
        #expect(box.selectedBlank?.name == "player ID")
        box.move(by: 1)
        #expect(box.selected.isEmpty)
        #expect(box.before == "/mute {player ID}")
        box.deleteBackward()
        #expect(box.text == "/mute  {minutes} {reason}")
        box.select(8, 12)
        #expect(box.selected == "{minutes}")
    }

    @Test func theSameBlankIsAskedOnce() {
        var box = BoxText()
        box.put(Macro(text: "Player {player ID}, this is about {player ID}: {what}"))
        box.insert("88")
        box.goToNextBlank()
        #expect(box.text == "Player 88, this is about 88: {what}")
        #expect(box.selectedBlank?.name == "what")
        #expect(box.before == "Player 88, this is about 88: ")
    }

    @Test func aDeletedAnswerIsNotRemembered() {
        var box = BoxText()
        box.put(Macro(text: "Hi {name}!"))
        box.insert("A")
        box.deleteBackward()
        let result6 = box.goToNextBlank()
        #expect(!result6)
        let result7 = box.takeAnswers()
        #expect(result7.isEmpty)
        #expect(box.text == "Hi !")
    }

    @Test func bracesThatNobodyKnowsAreText() {
        var box = BoxText("look {here} please")
        #expect(box.blanks.isEmpty)
        box.select(7, 7)
        #expect(box.selected.isEmpty)
        box.put(Macro(text: "{here"))
        #expect(box.blanks.isEmpty)
        #expect(box.text == "look {h {hereere} please")
    }

    @Test func aMacroGoesInAtTheCursorButACommandStandsAlone() {
        var box = BoxText("Hello.")
        box.put(Macro(text: "Thank you."))
        #expect(box.text == "Hello. Thank you.")
        box.put(Macro(text: "/help"))
        #expect(box.text == "/help")
        #expect(box.isCommand)
        #expect(!BoxText("and/or").isCommand)
    }

    @Test func survivesBeingSaved() throws {
        var box = command()
        box.insert("5")
        var again = try JSONDecoder().decode(BoxText.self, from: JSONEncoder().encode(box))
        #expect(again == box)
        again.goToNextBlank()
        let result8 = again.takeAnswers()
        #expect(result8.map(\.text) == ["5"])
        #expect(again.selectedBlank?.answers == ["30", "60"])
    }
}

@Suite struct MacroTests {
    @Test func readsBlanksWithAndWithoutAnswers() {
        let macro = Macro(text: "Hi { your name }, {reason:one|two | } and {reason: three} {yes | no} {} {a\nb} {x")
        let parts = macro.parts
        #expect(parts.text == "Hi {your name}, {reason} and {reason} {choose} {} {a\nb} {x")
        #expect(parts.answers == ["your name": [], "reason": ["one", "two", "three"], "choose": ["yes", "no"]])
    }

    @Test func getsANameWhenNobodyGaveItOne() {
        #expect(Macro(text: "  \n ").ready == nil)
        #expect(Macro(text: " Thank you for your patience, we will get back to you ").ready?.name == "Thank you for your patience, we")
        #expect(Macro(name: " My\nmacro ", text: "x", group: " A ").ready?.name == "My macro")
        #expect(Macro.ideas.allSatisfy { $0.ready == $0 })
    }

    @Test func takesWhatCameWithTheAppOnlyOnce() {
        let supplied = [Macro(name: "a", text: "1", group: "One"), Macro(name: "b", text: "2")]
        var list = MacroList([Macro(name: "mine", text: "0", group: "One")])
        let result9 = list.take(supplied)
        #expect(result9)
        #expect(list.macros.map(\.name) == ["mine", "a", "b"])
        #expect(list.groups == ["One", ""])
        list.macros.removeAll { $0.name == "a" }
        list.macros[1].text = "changed"
        let result10 = list.take(supplied)
        #expect(!result10)
        #expect(list.macros.map(\.text) == ["0", "changed"])
        let result11 = list.take(supplied + [Macro(name: "c", text: "3")])
        #expect(result11)
        #expect(list.macros.map(\.name) == ["mine", "b", "c"])
    }

    @Test func aCorrectedOneReplacesOnlyWhatTheUserLeftAlone() {
        var supplied = [Macro(name: "a", text: "1"), Macro(name: "b", text: "2"), Macro(name: "c", text: "3")]
        var list = MacroList()
        _ = list.take(supplied)
        list.macros[1].text = "my own"
        list.macros.remove(at: 2)
        for index in supplied.indices { supplied[index].text += "!" }
        let hasNew = list.take(supplied)
        #expect(hasNew)
        #expect(list.macros.map(\.text) == ["1!", "my own"])
        let hasMore = list.take(supplied)
        #expect(!hasMore)
    }
}

@Suite struct CommandLinesTests {
    private let post = "Please run:\n1. /mute 12 30 spam (Report #4) by Alex\n\n2) /mute 45 60 insults\n• `/reset 7`\n> **/kick 9 away**\nthanks / bye\n1/2 done\n/ 5"
    private let four = ["/mute 12 30 spam (Report #4) by Alex", "/mute 45 60 insults", "/reset 7", "/kick 9 away"]

    @Test func theyAreFoundInAMessage() {
        #expect(CommandLines.find(in: post) == four)
        #expect(CommandLines.find(in: "See https://a.b/c\nHello") == [])
        #expect(CommandLines.only(in: "\n `/reset 7` \n") == "/reset 7")
        #expect(CommandLines.only(in: "Do this\n/reset 7") == nil)
        #expect(CommandLines.only(in: "Hello") == nil)
    }

    @Test func eachGetsItsOwnCard() {
        var clips = Clips()
        clips.add(post, at: .now)
        #expect(clips.shown.map(\.text) == [post] + four)
        #expect(clips.current?.text == post && clips.newest?.commands == four)
        clips.markPasted(clips.shown[1].id, at: .now)
        #expect(clips.shown.map { $0.pasted != nil } == [false, true, false, false, false])
        // Copied again it is new again, and in the list only once.
        clips.add(four[0], at: .now)
        #expect(clips.shown.map(\.text) == [four[0], post] + four.dropFirst())
        #expect(clips.shown[0].pasted == nil && clips.shown[0].commands.isEmpty)
        // A list kept by an older version can still be read.
        let old = #"{"id":"6E1A9E0E-8E0B-4B52-9B0B-0A5B5C1D2E3F","text":"a","at":0,"isPinned":true}"#
        #expect((try? JSONDecoder().decode(Clip.self, from: Data(old.utf8)))?.isPinned == true)
    }

    @Test func theyGoOneAtATime() {
        var box = BoxText("Hello")
        box.lineUp(Array(four.prefix(2)))
        box.lineUp([four[2]])
        #expect(box.waiting == 3 && box.before == four[0])
        let first = box.takeMessage(byLine: true)
        #expect(first == four[0])
        #expect(box.waiting == 2 && box.before == four[1])
        let second = box.takeMessage(byLine: true)
        #expect(second == four[1])
        #expect(box.text == four[2] && box.after.isEmpty)
        let third = box.takeMessage(byLine: true)
        #expect(third == four[2] && box.isEmpty)
    }
}

@Suite struct ClipsTests {
    @Test func onlyWhatIsOnTheClipboardIsCurrent() {
        var clips = Clips()
        clips.add("one", at: .now)
        clips.pin(clips.shown[0].id)
        clips.add("two", at: .now)
        #expect(clips.current?.text == "two")
        clips.clear()
        #expect(clips.current == nil)
        #expect(clips.newest?.text == "one")
        clips.add("one", at: .now)
        #expect(clips.current?.text == "one")
        clips.add(String(repeating: "a", count: Clips.longest + 1), at: .now)
        #expect(clips.current == nil)
        clips.add("three", at: .now)
        clips.loseCurrent()
        #expect(clips.current == nil)
    }

    @Test func theNewestComesFirstAndNothingTwice() {
        var clips = Clips()
        let result12 = clips.add(" \n", at: .now)
        #expect(!result12)
        let result13 = clips.add(String(repeating: "a", count: Clips.longest + 1), at: .now)
        #expect(!result13)
        for text in ["one", "two", "one"] { clips.add(text, at: .now) }
        #expect(clips.shown.map(\.text) == ["one", "two"])
    }

    @Test func pinnedOnesStay() {
        var clips = Clips()
        clips.add("keep", at: .now)
        clips.pin(clips.shown[0].id)
        for number in 0..<(Clips.most + 5) { clips.add("\(number)", at: .now) }
        #expect(clips.shown.count == Clips.most + 1)
        #expect(clips.shown[0].text == "keep")
        clips.remove(clips.shown[1].id)
        #expect(clips.shown.count == Clips.most)
        clips.clear()
        #expect(clips.shown.map(\.text) == ["keep"])
    }

    @Test func theSharedFolderKeepsThemAll() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let link = KeyboardLink(directory: folder)
        #expect(link.readMacros() == MacroList())
        #expect(link.readUnsent() == nil)
        var (macros, clips) = (MacroList(), Clips())
        _ = macros.take(Macro.ideas)
        clips.add("copied", at: Date(timeIntervalSince1970: 5))
        let unsent = KeyboardLink.Unsent(box: BoxText("half a mess"), gone: BoxText("the last one"), at: Date(timeIntervalSince1970: 9))
        try link.writeMacros(macros)
        try link.writeClips(clips)
        try link.writeUnsent(unsent)
        #expect(link.readMacros() == macros)
        #expect(link.readClips() == clips)
        #expect(link.readUnsent() == unsent)
    }
}
