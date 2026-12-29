import XCTest

/// Uses the real keyboard in a simulator, with a set sentence in place of a voice and set
/// rewrites in place of the AI. What it proves is that the right words land in the box.
@MainActor
final class KeyboardTests: XCTestCase {
    private let formal = "Good evening, I am unable to attend the meeting tonight."
    private let shorter = "Can't come tonight, sorry."
    private let said = "um hey i cant come to the the meeting tonight sorry"

    override func setUp() async throws { continueAfterFailure = false }

    func testTonesInAnOrdinaryBox() {
        let app = launch([])
        let box = app.descendants(matching: .any)["demoBox"].firstMatch
        XCTAssertTrue(box.waitForExistence(timeout: 20))
        box.tap()
        tryEveryTone(app, name: "message") { box.value as? String ?? "" }
    }

    /// A tone picked after the message was sent must not type that message again.
    func testASentMessageStaysSent() {
        let app = launch([])
        let box = app.descendants(matching: .any)["demoBox"].firstMatch
        XCTAssertTrue(box.waitForExistence(timeout: 20))
        box.tap()
        showSaywell(app)
        app.buttons["tone-clean"].tap()
        app.buttons["dictateMic"].tap()
        expect("the tidied words") { (box.value as? String ?? "").contains("meeting tonight") }
        app.buttons["send"].tap()
        expect("an empty box") { !(box.value as? String ?? "").contains("meeting") }
        app.buttons["tone-formal"].tap()
        RunLoop.current.run(until: Date.now + 2)
        XCTAssertFalse((box.value as? String ?? "").contains("meeting"), "The sent message came back")
    }

    func testTonesInAGame() {
        let app = launch(["-game", "-typesAtOnce"])
        let chat = app.staticTexts["gameChat"]
        XCTAssertTrue(chat.waitForExistence(timeout: 20))
        tryEveryTone(app, name: "game") { String(chat.label.dropFirst().dropLast()) }
    }

    /// A game never empties the box it reads from, so the keyboard has to know by itself where
    /// a new message starts.
    func testTheNextMessageInAGame() {
        let app = launch(["-game", "-typesAtOnce"])
        let chat = app.staticTexts["gameChat"]
        let sent = app.staticTexts["gameSent"]
        XCTAssertTrue(chat.waitForExistence(timeout: 20))
        showSaywell(app)
        app.buttons["tone-formal"].tap()
        app.buttons["dictateMic"].tap()
        expect("a formal message on one line") { chat.label == "[\(self.formal)]" }
        XCTAssertFalse(sent.label.contains("["), "A line break sent the message early: \(sent.label)")

        press("send", in: app)
        expect("the message sent") { chat.label == "[]" && sent.label.contains("[\(self.formal)]") }
        app.buttons["tone-shorter"].tap()
        RunLoop.current.run(until: Date.now + 1.5)
        XCTAssertEqual(chat.label, "[]", "The sent message came back")
        app.buttons["dictateMic"].tap()
        expect("the next message, with no space in front") { chat.label == "[\(self.shorter)]" }
        picture("game-6-next-message")
    }

    /// Every size of the keyboard in a game, with a dictation from the bar alone.
    func testKeyboardSizes() {
        let app = launch(["-game", "-typesAtOnce"])
        let chat = app.staticTexts["gameChat"]
        XCTAssertTrue(chat.waitForExistence(timeout: 20))
        showSaywell(app)
        let (smaller, bigger) = (app.buttons["Smaller keyboard"], app.buttons["Bigger keyboard"])
        // It may have been left at another size by the test before.
        biggest(app)
        picture("size-1-full")
        smaller.tap()
        XCTAssertTrue(bigger.waitForExistence(timeout: 5), "No way back to the big keys")
        picture("size-2-low")
        press("h", in: app)
        press("i", in: app)
        expect("two letters") { chat.label.lowercased() == "[hi]" }
        // A pull down on a letter types its second character.
        let q = app.keys.matching(NSPredicate(format: "label ==[c] 'q'")).firstMatch
        q.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4))
            .press(forDuration: 0.05, thenDragTo: q.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 1.1)))
        expect("a number from the letter Q") { chat.label.lowercased() == "[hi1]" }
        press("numbers", in: app)
        picture("size-3-numbers")
        press("letters", in: app)
        press("send", in: app)
        expect("the message sent") { chat.label == "[]" }

        smaller.tap()
        XCTAssertTrue(app.buttons["return"].waitForExistence(timeout: 5), "The bar has no Return")
        picture("size-4-bar")
        app.buttons["tone-formal"].tap()
        app.buttons["dictateMic"].tap()
        expect("a formal message from the bar") { chat.label == "[\(self.formal)]" }
        picture("size-5-bar-typed")
        app.buttons["return"].tap()
        expect("the message sent from the bar") { chat.label == "[]" }
        bigger.tap()
        XCUIDevice.shared.orientation = .portrait
        RunLoop.current.run(until: Date.now + 2)
        picture("size-6-low-upright")
        bigger.tap()
        RunLoop.current.run(until: Date.now + 1)
        picture("size-7-full-upright")
        press("emoji", in: app)
        RunLoop.current.run(until: Date.now + 1)
        picture("size-8-emoji")
    }

    /// The key that hides the keyboard, also while looking for an emoji. A tap on the box has to
    /// bring the keyboard back every time.
    func testHidingTheKeyboard() {
        let app = launch([])
        let box = app.descendants(matching: .any)["demoBox"].firstMatch
        let (mic, search) = (app.buttons["dictateMic"], app.buttons["End emoji search"])
        let isUp = { mic.exists && mic.isHittable }
        showSaywell(app)
        expect("the keyboard") { isUp() }
        press("Hide keyboard", in: app)
        expect("the keyboard gone") { !isUp() }
        box.tap()
        expect("the keyboard back after a tap") { isUp() }

        press("emoji", in: app)
        app.buttons["Search Emoji"].firstMatch.tap()
        XCTAssertTrue(search.waitForExistence(timeout: 5), "The search didn't open")
        press("Hide keyboard", in: app)
        expect("the keyboard gone during a search") { !(search.exists && search.isHittable) }
        box.tap()
        expect("the letters back after a tap") { isUp() }
    }

    /// Opens the pages people set the keyboard up with, and tries the Gemini key box.
    func testSetupAndSettings() {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestFakes", "-onboardingStep", "keyboardSetup"]
        start(app)
        XCTAssertTrue(app.staticTexts["Turn on Saywell."].waitForExistence(timeout: 20))
        picture("app-1-setup")

        app.launchArguments = ["-uiTestFakes"]
        start(app)
        let settings = app.buttons["Settings"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 20))
        let maker = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Created by Franklin'")).firstMatch
        XCTAssertTrue(maker.waitForExistence(timeout: 10), "The home page doesn't say who made this")
        picture("app-0-home")
        settings.tap()
        XCTAssertTrue(app.switches["In games"].waitForExistence(timeout: 10), "Settings didn't open")
        picture("app-0-settings")
        let gemini = app.descendants(matching: .any)["Gemini, online"].firstMatch
        open("AI and online dictation", in: app, showing: gemini)
        gemini.tap()
        let box = app.secureTextFields.firstMatch
        XCTAssertTrue(box.waitForExistence(timeout: 10), "No box for the key")
        picture("app-2-gemini")
        let model = app.descendants(matching: .any)["geminiModel"].firstMatch
        scroll(to: model, in: app)
        model.tap()
        let another = app.buttons["Another one…"].firstMatch
        XCTAssertTrue(another.waitForExistence(timeout: 10), "The models aren't a list to pick from")
        picture("app-2-models")
        another.tap()
        XCTAssertTrue(app.textFields["geminiModelName"].waitForExistence(timeout: 10), "No box for another model")
        app.swipeDown()
        app.descendants(matching: .any)["Apple, on this iPad"].firstMatch.tap()
        XCTAssertTrue(box.waitForNonExistence(timeout: 10), "The key box stayed after going back to Apple")
        let online = app.switches["listensOnline"].firstMatch
        if online.switches.firstMatch.exists { online.switches.firstMatch.tap() } else { online.tap() }
        XCTAssertTrue(box.waitForExistence(timeout: 10), "Online dictation doesn't ask for the key")
        picture("app-2-online")
        if online.switches.firstMatch.exists { online.switches.firstMatch.tap() } else { online.tap() }
        XCTAssertTrue(box.waitForNonExistence(timeout: 10), "The key box stayed after turning it off")

        let back = app.navigationBars.buttons.firstMatch
        if back.exists, back.isHittable { back.tap() }
        let record = app.switches["Record from the app"]
        scroll(to: record, in: app)
        XCTAssertTrue(record.exists, "No switch to record from the app")
        open("Checks", in: app, showing: app.staticTexts["Shared folder"])
        picture("app-3-checks")
    }

    /// Every page on the way through a dictation, then the keyboard. The script runs this once
    /// in light and once in dark, to look at the pictures.
    func testEveryPage() {
        // Turns the stand-ins for the AI on, which stay on.
        launch([]).terminate()
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestFakes"]
        start(app)
        let mic = app.buttons["recordButton"]
        let stop = app.buttons["primaryButton"]
        XCTAssertTrue(mic.waitForExistence(timeout: 20))
        RunLoop.current.run(until: Date.now + 1.5)
        picture("page-1-home")
        for _ in 0..<2 where !stop.exists {
            mic.tap()
            _ = stop.waitForExistence(timeout: 6)
        }
        RunLoop.current.run(until: Date.now + 3)
        picture("page-2-recording")
        stop.tap()
        XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 12), "The dictation never finished")
        RunLoop.current.run(until: Date.now + 1.5)
        picture("page-3-finished")
        app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'thursday'")).firstMatch.tap()
        XCTAssertTrue(app.buttons["Redo"].waitForExistence(timeout: 10), "The dictation didn't open")
        picture("page-4-dictation")
        app.buttons["Settings"].firstMatch.tap()
        XCTAssertTrue(app.switches["In games"].waitForExistence(timeout: 10), "Settings didn't open")
        picture("page-5-settings")
        open("Macros", in: app, showing: app.buttons["New macro"])
        app.buttons["New macro"].tap()
        let macro = app.descendants(matching: .any)["macroText"].firstMatch
        XCTAssertTrue(macro.waitForExistence(timeout: 10), "The new macro didn't open")
        macro.tap()
        macro.typeText("Hi, this is {name}. {answer: yes | no}")
        expect("the blanks named") { app.staticTexts["Blanks: answer (yes, no) · name"].exists }
        picture("page-5b-macro")
        app.buttons["Save"].tap()
        expect("the macro in the list") { app.staticTexts["Hi, this is {name}. {answer}"].exists }
        picture("page-5c-macros")
        open("Tones", in: app, showing: app.buttons["New tone"])
        picture("page-6-tones")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Radio'")).firstMatch.tap()
        XCTAssertTrue(app.buttons["Save"].waitForExistence(timeout: 10), "The idea didn't open")
        picture("page-7-tone")
        app.buttons["Save"].tap()
        let field = app.descendants(matching: .any)["tryField"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("i cant come to the meeting tonight")
        app.buttons["Try it in every tone"].tap()
        expect("an answer in the new tone") { app.staticTexts["Can't make the meeting tonight. Over."].exists }
        picture("page-8-tries")
    }

    /// The app says when it runs out and plans a reminder. A backup is saved as a file, and brings back a
    /// macro that was deleted since.
    func testRenewalAndBackup() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestFakes", "-endsIn", "20"]
        start(app)
        let ends = NSPredicate(format: "label BEGINSWITH 'Works until'")
        XCTAssertTrue(app.staticTexts.matching(ends).firstMatch.waitForExistence(timeout: 20), "The home page doesn't say when it ends")
        picture("keep-1-home")
        app.buttons["Settings"].firstMatch.tap()
        XCTAssertTrue(app.switches["In games"].waitForExistence(timeout: 10), "Settings didn't open")
        open("Macros", in: app, showing: app.buttons["New macro"])
        app.buttons["New macro"].tap()
        let macro = app.descendants(matching: .any)["macroText"].firstMatch
        XCTAssertTrue(macro.waitForExistence(timeout: 10))
        macro.tap()
        macro.typeText("Keep this one")
        app.buttons["Save"].tap()
        let kept = app.staticTexts["Keep this one"].firstMatch
        expect("the macro in the list") { kept.exists }

        open("Renewal and backup", in: app, showing: app.buttons["Save a backup"])
        let reminder = app.switches["remindToRenew"].firstMatch
        XCTAssertTrue(reminder.waitForExistence(timeout: 5))
        if reminder.switches.firstMatch.exists { reminder.switches.firstMatch.tap() } else { reminder.tap() }
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow"]
        let planned = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Next reminder'")).firstMatch
        // iOS asks when it is ready to, and a tap too early doesn't count.
        for _ in 0..<4 where !planned.exists {
            if allow.waitForExistence(timeout: 10) { allow.tap() }
            _ = planned.waitForExistence(timeout: 5)
        }
        expect("a reminder planned") { planned.exists }
        picture("keep-2-page")

        app.buttons["Save a backup"].tap()
        let save = app.buttons.matching(NSPredicate(format: "label IN {'Save', 'Move', 'Export'}")).firstMatch
        // A simulator takes its time to open the window with the files.
        _ = save.waitForExistence(timeout: 60)
        picture("keep-3-save")
        XCTAssertTrue(save.exists, "The place to save it didn't open")
        save.tap()
        let replace = app.buttons["Replace"].firstMatch
        if replace.waitForExistence(timeout: 3) { replace.tap() }
        expect("the backup saved") { app.staticTexts["lastBackup"].exists }

        open("Macros", in: app, showing: app.buttons["New macro"])
        for _ in 0..<3 where !app.buttons["Delete"].firstMatch.exists {
            kept.swipeLeft()
            _ = app.buttons["Delete"].firstMatch.waitForExistence(timeout: 4)
        }
        app.buttons["Delete"].firstMatch.tap()
        expect("the macro deleted") { !kept.exists }

        open("Renewal and backup", in: app, showing: app.buttons["Put a backup back"])
        app.buttons["Put a backup back"].tap()
        let file = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Saywell backup'")).firstMatch
        let folder = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'On My iPad'")).firstMatch
        _ = folder.waitForExistence(timeout: 60)
        if !file.exists, folder.exists { folder.tap() }
        _ = file.waitForExistence(timeout: 20)
        picture("keep-4-pick")
        XCTAssertTrue(file.exists, "The backup isn't there")
        let put = app.buttons["Put it back"].firstMatch
        for _ in 0..<3 where !put.exists && file.exists {
            // On its picture: a tap on the name does nothing.
            file.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).tap()
            _ = put.waitForExistence(timeout: 10)
        }
        if !put.exists {
            // The simulator's file window often ignores a tap on a file. The rest doesn't need it.
            print("NOTE the file window ignored the taps")
            app.terminate()
            app.launchArguments.append("-picksLastBackup")
            start(app)
            app.buttons["Settings"].firstMatch.tap()
            open("Renewal and backup", in: app, showing: app.buttons["Put a backup back"])
            app.buttons["Put a backup back"].tap()
        }
        XCTAssertTrue(put.waitForExistence(timeout: 10), "It doesn't ask first")
        picture("keep-5-ask")
        put.tap()
        expect("what came back") { app.staticTexts["backupResult"].exists && app.staticTexts["backupResult"].label.contains("1 macro") }
        picture("keep-6-back")
        open("Macros", in: app, showing: app.buttons["New macro"])
        expect("the macro back in the list") { kept.exists }
        open("Guide", in: app, showing: app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Speak'")).firstMatch)
        picture("keep-7-guide")

        // The keyboard says it too.
        app.terminate()
        let game = launch(["-game", "-endsIn", "20"])
        XCTAssertTrue(game.staticTexts["gameChat"].waitForExistence(timeout: 20))
        showSaywell(game)
        XCTAssertTrue(game.staticTexts.matching(ends).firstMatch.waitForExistence(timeout: 15), "The keyboard doesn't say when it ends")
        picture("keep-8-keyboard")
        launch([]).terminate()
    }

    /// In a game a message is written in the keyboard's own box. Nothing reaches the chat before a
    /// tap says so, whatever is done with it, and at every size of the keyboard.
    func testWritingHereFirst() {
        let app = launch(["-game", "-ownTones"])
        let (chat, sent) = (app.staticTexts["gameChat"], app.staticTexts["gameSent"])
        XCTAssertTrue(chat.waitForExistence(timeout: 20))
        showSaywell(app)
        let (mic, bigger, smaller) = (app.buttons["dictateMic"], app.buttons["Bigger keyboard"], app.buttons["Smaller keyboard"])
        biggest(app)
        picture("box-1-empty")
        app.buttons["tone-clean"].tap()
        mic.tap()
        expect("the tidied words, shown") { self.shown(app).contains("meeting tonight") }
        app.buttons["tone-formal"].tap()
        expect("the formal words, shown") { self.shown(app) == self.formal }
        picture("box-2-formal")
        app.buttons["Use my exact words"].tap()
        expect("the exact words, shown") { self.shown(app) == self.said }
        app.buttons["Radio"].tap()
        expect("a tone of the user's own") { self.shown(app) == "Can't make the meeting tonight. Over." }
        app.buttons["tone-formal"].tap()
        expect("the formal words again") { self.shown(app) == self.formal }
        mic.tap()
        expect("more said after it") { self.shown(app) == "\(self.formal) \(self.formal)" }
        XCTAssertEqual(chat.label, "[]", "It was typed too early")
        app.buttons["boxClear"].tap()
        expect("an empty box") { self.shown(app).isEmpty }
        app.buttons["Bring back the last message"].tap()
        expect("the message back") { self.shown(app) == "\(self.formal) \(self.formal)" }
        app.buttons["boxClear"].tap()
        expect("an empty box again") { self.shown(app).isEmpty }

        // Correcting: with the arrows, by tapping a word twice, and with the finger.
        for letter in ["h", "e", "l", "o"] { press(letter, in: app) }
        expect("a word with a capital") { self.shown(app) == "Helo" }
        app.buttons["boxBack"].tap()
        press("l", in: app)
        expect("a letter in the middle") { self.shown(app) == "Hello" }
        let text = app.descendants(matching: .any)["boxText"].firstMatch
        let start = text.coordinate(withNormalizedOffset: .zero)
        start.withOffset(CGVector(dx: 30, dy: 21)).doubleTap()
        RunLoop.current.run(until: Date.now + 0.5)
        picture("box-3-selected")
        press("n", in: app)
        press("o", in: app)
        expect("another word in its place") { self.shown(app) == "No" }
        start.withOffset(CGVector(dx: 14, dy: 21)).tap()
        press("o", in: app)
        expect("a letter where the finger was") { self.shown(app) == "ONo" }
        RunLoop.current.run(until: Date.now + 0.6)
        XCTAssertEqual(chat.label, "[]", "The keys typed into the game")
        app.buttons["boxMain"].tap()
        expect("the message sent") { chat.label == "[]" && sent.label.contains("[ONo]") }
        expect("an empty box after sending") { self.shown(app).isEmpty }

        smaller.tap()
        mic.tap()
        expect("a formal message at once") { self.shown(app) == self.formal }
        picture("box-4-low")
        app.buttons["boxPut"].tap()
        expect("the message in the chat") { chat.label == "[\(self.formal)]" }
        XCTAssertFalse(sent.label.contains(self.formal), "It was sent too early: \(sent.label)")
        press("send", in: app)
        expect("the message sent from the chat") { chat.label == "[]" && sent.label.contains("[\(self.formal)]") }

        smaller.tap()
        app.buttons["tone-shorter"].tap()
        mic.tap()
        expect("the box above the bar") { self.shown(app) == self.shorter }
        picture("box-5-bar")
        app.buttons["boxMain"].tap()
        expect("the message sent at once") { chat.label == "[]" && sent.label.contains("[\(self.shorter)]") }

        // Closing the keyboard keeps a message that isn't sent.
        bigger.tap()
        mic.tap()
        expect("a message that waits") { self.shown(app) == self.shorter }
        XCUIDevice.shared.orientation = .portrait
        RunLoop.current.run(until: Date.now + 2)
        picture("box-6-upright")
        XCUIDevice.shared.press(.home)
        // Asked before it has left, the simulator stays on the home screen.
        _ = app.wait(for: .runningBackground, timeout: 10)
        app.activate()
        if !app.wait(for: .runningForeground, timeout: 10) { app.activate() }
        expect("the message again") { self.shown(app) == self.shorter }
    }

    /// While the keyboard listens, nothing in its box can be tapped. Send would end the dictation, lose
    /// the words and leave the microphone on.
    func testTheBoxRestsWhileListening() {
        let app = launch(["-game", "-listens", "-says", "the second part"])
        let (chat, sent) = (app.staticTexts["gameChat"], app.staticTexts["gameSent"])
        XCTAssertTrue(chat.waitForExistence(timeout: 20))
        showSaywell(app)
        app.buttons["tone-clean"].tap()
        for letter in ["o", "k"] { press(letter, in: app) }
        expect("two letters") { self.shown(app) == "Ok" }
        let (mic, done) = (app.buttons["dictateMic"], app.buttons["Finish dictation"])
        mic.tap()
        XCTAssertTrue(done.waitForExistence(timeout: 10), "It doesn't listen")
        for name in ["boxMain", "boxPut", "boxCopy", "boxClear"] {
            app.buttons[name].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
        picture("box-7-listening")
        XCTAssertTrue(done.exists, "It stopped listening")
        XCTAssertEqual(shown(app), "Ok")
        done.tap()
        expect("both parts") { self.shown(app).lowercased().contains("ok the second part") }
        XCTAssertEqual(chat.label, "[]", "It was typed too early")
        XCTAssertFalse(sent.label.lowercased().contains("ok"), "It was sent: \(sent.label)")
        mic.tap()
        XCTAssertTrue(done.waitForExistence(timeout: 10), "The microphone is dead")
        done.tap()
        expect("a third part") { self.shown(app).lowercased().components(separatedBy: "the second part").count == 3 }
    }

    /// A command with blanks: numbers for the ID, answers to choose from, and nothing is sent
    /// before all of it is filled in.
    func testMacros() {
        let app = launch(["-game", "-macros"])
        let (chat, sent) = (app.staticTexts["gameChat"], app.staticTexts["gameSent"])
        XCTAssertTrue(chat.waitForExistence(timeout: 20))
        showSaywell(app)
        biggest(app)
        app.buttons["Smaller keyboard"].tap()
        let macros = app.buttons["toolMacros"]
        macros.tap()
        XCTAssertTrue(app.staticTexts["Mute"].waitForExistence(timeout: 5), "No macros")
        picture("macro-1-list")
        app.buttons["Messages"].tap()
        expect("only the messages") { !app.staticTexts["Mute"].exists && app.staticTexts["Greeting"].exists }
        app.buttons["Commands"].tap()
        app.staticTexts["Mute"].tap()
        expect("the command with its blanks") { self.shown(app) == "/mute {player ID} {minutes} {reason}" }
        picture("macro-2-blanks")
        press("1", in: app)
        press("7", in: app)
        expect("the ID in its place") { self.shown(app) == "/mute 17 {minutes} {reason}" }
        XCTAssertEqual(app.buttons["boxMain"].label, "Next")
        app.buttons["boxMain"].tap()
        XCTAssertTrue(app.buttons["120"].waitForExistence(timeout: 5), "No answers to choose from")
        picture("macro-3-answers")
        app.buttons["120"].tap()
        app.buttons["spam"].tap()
        expect("all of it filled in") { self.shown(app) == "/mute 17 120 spam" }
        XCTAssertEqual(chat.label, "[]", "It was typed too early")
        XCTAssertEqual(app.buttons["boxMain"].label, "Send")
        app.buttons["boxMain"].tap()
        expect("the command sent") { sent.label.contains("[/mute 17 120 spam]") }

        // The same player again.
        macros.tap()
        app.staticTexts["Check"].tap()
        XCTAssertTrue(app.buttons["17"].waitForExistence(timeout: 5), "The last ID isn't offered")
        app.buttons["17"].tap()
        expect("the last ID in its place") { self.shown(app) == "/check 17" }
        press("send", in: app)
        expect("the second command sent") { sent.label.contains("[/check 17]") }

        // Two commands go out one after the other.
        macros.tap()
        app.staticTexts["Both"].tap()
        XCTAssertTrue(app.buttons["17"].waitForExistence(timeout: 5), "The last ID isn't offered again")
        app.buttons["17"].tap()
        app.buttons["boxMain"].tap()
        expect("the first of two commands sent") { sent.label.contains("[/first 17]") && self.shown(app) == "/second 17" }
        XCTAssertFalse(sent.label.contains("/second"), "Both went out at once")
        RunLoop.current.run(until: Date.now + 0.8)
        app.buttons["boxMain"].tap()
        expect("the second of them sent") { sent.label.contains("[/second 17]") && self.shown(app).isEmpty }

        // One that can't be undone wants a second tap, and after a change it asks again.
        macros.tap()
        XCTAssertTrue(app.staticTexts["Check the ID first."].waitForExistence(timeout: 5), "The note isn't on its card")
        picture("macro-4-note")
        app.staticTexts["Reset"].tap()
        XCTAssertTrue(app.buttons["17"].waitForExistence(timeout: 5), "The last ID isn't offered for the third time")
        app.buttons["17"].tap()
        app.buttons["boxMain"].tap()
        expect("a question first") { app.buttons["boxMain"].label == "Sure?" }
        let page = app.staticTexts["panelText"]
        expect("the command and its note to read") { page.exists && page.label.contains("/reset 17") && page.label.contains("Check the ID first.") }
        picture("macro-5-sure")
        app.buttons["panelClose"].tap()
        expect("the question taken back") { app.buttons["boxMain"].label == "Send" && !page.exists }
        press("space", in: app)
        app.buttons["boxMain"].tap()
        expect("the question again") { app.buttons["boxMain"].label == "Sure?" }
        XCTAssertFalse(sent.label.contains("/reset"), "It went out at the first tap")
        RunLoop.current.run(until: Date.now + 1)
        app.buttons["boxMain"].tap()
        expect("the command sent after the second tap") { sent.label.contains("[/reset 17]") }

        // Two that belong together are asked about once.
        macros.tap()
        app.staticTexts["Twice"].tap()
        XCTAssertTrue(app.buttons["17"].waitForExistence(timeout: 5), "The last ID isn't offered for the pair")
        app.buttons["17"].tap()
        app.buttons["boxMain"].tap()
        expect("both commands to read") { page.exists && page.label.contains("/once 17") && page.label.contains("/twice 17") }
        picture("macro-6-pair")
        XCTAssertFalse(sent.label.contains("/once"), "The pair went out at the first tap")
        RunLoop.current.run(until: Date.now + 1)
        app.buttons["panelAction"].tap()
        expect("the first of the pair sent") { sent.label.contains("[/once 17]") && self.shown(app) == "/twice 17" }
        XCTAssertFalse(sent.label.contains("/twice"), "The pair went out at once")
        RunLoop.current.run(until: Date.now + 0.8)
        XCTAssertEqual(app.buttons["boxMain"].label, "Send")
        app.buttons["boxMain"].tap()
        expect("the second of the pair sent") { sent.label.contains("[/twice 17]") && self.shown(app).isEmpty }

        // A message can become a macro.
        for letter in ["o", "k"] { press(letter, in: app) }
        macros.tap()
        app.buttons["panelAction"].tap()
        expect("the letters back") { app.keys["q"].exists || app.keys["Q"].exists }
        macros.tap()
        app.buttons["All"].tap()
        XCTAssertTrue(app.staticTexts["Ok"].waitForExistence(timeout: 5), "It wasn't saved")
    }

    /// With many macros, the ones used last are the first to be shown.
    func testManyMacros() {
        let app = launch(["-game", "-macros", "-many"])
        XCTAssertTrue(app.staticTexts["gameChat"].waitForExistence(timeout: 20))
        showSaywell(app)
        biggest(app)
        let (macros, sent) = (app.buttons["toolMacros"], app.staticTexts["gameSent"])
        macros.tap()
        app.buttons["More"].tap()
        XCTAssertTrue(app.staticTexts["Reply number 26"].waitForExistence(timeout: 5), "The group is empty")
        picture("many-1-group")
        app.staticTexts["Reply number 26"].tap()
        expect("the reply in the box") { self.shown(app) == "This is reply number 26." }
        app.buttons["boxMain"].tap()
        expect("the reply sent") { sent.label.contains("[This is reply number 26.]") }
        RunLoop.current.run(until: Date.now + 1)
        macros.tap()
        app.buttons["Last used"].tap()
        expect("only the one used last") { app.staticTexts["Reply number 26"].exists && !app.staticTexts["Reply number 27"].exists }
        app.buttons["All"].tap()
        expect("all of them") { app.staticTexts["Greeting"].exists }
        picture("many-2-all")
    }

    /// Copying without selecting, pasting, and the list of what was copied.
    func testCopyAndPaste() {
        let app = launch([])
        let box = app.descendants(matching: .any)["demoBox"].firstMatch
        XCTAssertTrue(box.waitForExistence(timeout: 20))
        box.tap()
        showSaywell(app)
        let words = { box.value as? String ?? "" }
        biggest(app)
        app.buttons["toolClips"].tap()
        XCTAssertTrue(app.buttons["panelClose"].waitForExistence(timeout: 5), "The list didn't open")
        app.buttons["panelClose"].tap()
        for letter in ["o", "n", "e"] { press(letter, in: app) }
        app.buttons["toolCopy"].tap()
        app.buttons["send"].tap()
        expect("an empty box") { !words().contains("ne") }
        app.buttons["toolPaste"].tap()
        expect("the copied text") { words().contains("One") }
        press("space", in: app)
        for letter in ["t", "w", "o"] { press(letter, in: app) }
        app.buttons["toolCopy"].tap()
        app.buttons["send"].tap()
        expect("an empty box again") { !words().contains("ne") }

        app.buttons["toolClips"].tap()
        let first = app.staticTexts.matching(identifier: "cardText").matching(NSPredicate(format: "label == 'One'")).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 5), "The first copy is gone")
        picture("clips-1-list")
        app.buttons.matching(identifier: "cardPin").element(boundBy: 1).tap()
        app.buttons["panelAction"].tap()
        app.buttons["panelAction"].tap()
        expect("only the pinned one") { app.staticTexts.matching(identifier: "cardText").count == 1 && first.exists }
        first.tap()
        expect("the older text") { words().contains("One") && !words().contains("two") }
        // A box can be opened in any app, and closed again.
        app.buttons["toolBox"].tap()
        press("a", in: app)
        expect("a letter in the keyboard's box") { self.shown(app).lowercased() == "a" }
        picture("clips-2-box")
        app.buttons["boxMain"].tap()
        expect("the letter in the app") { words().lowercased().hasSuffix("a") }
        app.buttons["toolBox"].tap()
        press("b", in: app)
        expect("a letter in the app") { words().lowercased().hasSuffix("b") }
    }

    /// "Exact" types what was heard, with its ums and repeats, and another tone can still follow.
    func testNoCleaning() {
        let app = launch(["-typesAtOnce"])
        let box = app.descendants(matching: .any)["demoBox"].firstMatch
        XCTAssertTrue(box.waitForExistence(timeout: 20))
        box.tap()
        let words = { (box.value as? String ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        showSaywell(app)
        app.buttons["tone-exact"].tap()
        app.buttons["dictateMic"].tap()
        expect("every word as it was heard") { words().lowercased().contains("um hey i cant come to the the meeting tonight sorry") }
        picture("exact-1")
        app.buttons["tone-formal"].tap()
        expect("a formal message") { words() == self.formal }
        app.buttons["tone-exact"].tap()
        expect("the exact words again") { words().lowercased().contains("the the meeting") }
        app.buttons["tone-clean"].tap()
        expect("without the ums") { !words().lowercased().contains("um ") && !words().contains("the the") }
    }

    /// A copied message with several commands: each has a card, and all of them can go one after the other.
    func testCopiedCommands() {
        let app = launch(["-game", "-macros", "-copied"])
        let sent = app.staticTexts["gameSent"]
        XCTAssertTrue(sent.waitForExistence(timeout: 20))
        showSaywell(app)
        biggest(app)
        let (tool, main) = (app.buttons["toolClips"], app.buttons["boxMain"])
        let card = { (start: String) in
            app.staticTexts.matching(identifier: "cardText").matching(NSPredicate(format: "label BEGINSWITH %@", start)).firstMatch
        }
        tool.tap()
        expect("the message and its three commands") { app.staticTexts.matching(identifier: "cardText").count == 4 }
        picture("commands-1-list")
        card("/mute 45").tap()
        expect("one command in the box") { self.shown(app) == "/mute 45 60 insults" }
        main.tap()
        expect("that one sent") { sent.label.contains("[/mute 45 60 insults]") }
        RunLoop.current.run(until: Date.now + 1)
        tool.tap()
        XCTAssertTrue(app.staticTexts["✓ Pasted"].waitForExistence(timeout: 5), "It doesn't show which was used")
        picture("commands-2-used")
        card("Please").tap()
        expect("all three in the box") { self.shown(app).hasPrefix("/mute 12 30 spam") && self.shown(app).hasSuffix("/reset 7") }
        picture("commands-3-lined-up")
        main.tap()
        expect("the first sent") { sent.label.contains("[/mute 12 30 spam]") }
        expect("two left") { self.shown(app).hasPrefix("/mute 45 60 insults") }
        RunLoop.current.run(until: Date.now + 1)
        main.tap()
        expect("the last one left") { self.shown(app) == "/reset 7" }
        RunLoop.current.run(until: Date.now + 1)
        main.tap()
        // A serious command is asked about, whoever wrote it.
        XCTAssertTrue(app.staticTexts["panelText"].waitForExistence(timeout: 5), "It isn't asked about")
        XCTAssertFalse(sent.label.contains("/reset"))
        RunLoop.current.run(until: Date.now + 1)
        app.buttons["panelAction"].tap()
        expect("the last one sent") { sent.label.contains("[/reset 7]") }
    }

    /// "Make it formal" and the like are done, not typed.
    func testSpokenCommands() {
        let app = launch([
            "-typesAtOnce", "-ownTones", "-says",
            "\(said) make it former|make it shorter|scratch that|tell him to make it formal|i cant make the meeting tonight make it radio",
        ])
        let box = app.descendants(matching: .any)["demoBox"].firstMatch
        XCTAssertTrue(box.waitForExistence(timeout: 20))
        box.tap()
        let words = { (box.value as? String ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        showSaywell(app)
        let mic = app.buttons["dictateMic"]
        app.buttons["tone-clean"].tap()
        mic.tap()
        expect("a formal message") { words() == self.formal }
        XCTAssertTrue(app.buttons["tone-clean"].isSelected, "A spoken tone is for one message")
        mic.tap()
        expect("a shorter one in its place") { words() == self.shorter }
        mic.tap()
        expect("nothing left") { !words().contains("tonight") }
        mic.tap()
        expect("a message about a tone") { words().lowercased().contains("tell him to make it formal") }
        picture("spoken-1-message")
        mic.tap()
        expect("the tone called by its name") { words().hasSuffix("Can't make the meeting tonight. Over.") }
        picture("spoken-2-own-tone")
    }

    /// Opens the keyboard again and again, types, dictates and changes the tone. The keyboard writes
    /// down how long each took.
    func testSpeed() {
        let app = launch(["-typesAtOnce"])
        let box = app.descendants(matching: .any)["demoBox"].firstMatch
        XCTAssertTrue(box.waitForExistence(timeout: 20))
        box.tap()
        showSaywell(app)
        let mic = app.buttons["dictateMic"]
        for _ in 0..<8 {
            app.terminate()
            start(app)
            XCTAssertTrue(mic.waitForExistence(timeout: 20))
        }
        for word in ["the", "quick", "brown", "fox", "jumps", "over"] {
            for letter in word { press(String(letter), in: app) }
            press("space", in: app)
        }
        for _ in 0..<3 {
            app.buttons["tone-clean"].tap()
            mic.tap()
            expect("the words") { (box.value as? String ?? "").contains("meeting tonight") }
            app.buttons["tone-formal"].tap()
            app.buttons["tone-shorter"].tap()
            app.buttons["tone-formal"].tap()
        }
        press("Hide keyboard", in: app)
        RunLoop.current.run(until: Date.now + 2)
    }

    /// Space puts a typo right from the very first word, when Apple's dictionary is still being read
    /// and the keyboard's own list judges, and also later, when Apple's is there.
    func testCorrections() {
        let app = launch(["-typesAtOnce"])
        let box = app.descendants(matching: .any)["demoBox"].firstMatch
        XCTAssertTrue(box.waitForExistence(timeout: 20))
        box.tap()
        showSaywell(app)
        func words() -> [String] { (box.value as? String ?? "").lowercased().split(whereSeparator: \.isWhitespace).map(String.init) }
        for key in ["t", "e", "h", "space"] { press(key, in: app) }
        expect("the first word put right") { words() == ["the"] }
        RunLoop.current.run(until: Date.now + 12)
        for key in ["t", "e", "h", "space"] { press(key, in: app) }
        expect("the second word put right") { words() == ["the", "the"] }
        press("Hide keyboard", in: app)
        RunLoop.current.run(until: Date.now + 2)
    }

    /// The AI starts when the speaker pauses, so that its answer is there when they are done. And a
    /// tone it has made before comes back at once. The stand-in for the AI takes eight seconds.
    func testWorkingAhead() {
        let app = launch(["-typesAtOnce", "-listens", "-says", "Hey I cant come to the meeting tonight sorry.", "-thinks", "8"])
        let box = app.descendants(matching: .any)["demoBox"].firstMatch
        XCTAssertTrue(box.waitForExistence(timeout: 20))
        box.tap()
        showSaywell(app)
        func words() -> String { (box.value as? String ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        func time(_ what: String, _ isTrue: @escaping () -> Bool) -> Double {
            let start = Date.now
            expect(what, isTrue)
            return Date.now.timeIntervalSince(start)
        }

        app.buttons["tone-formal"].tap()
        app.buttons["dictateMic"].tap()
        let done = app.buttons["Finish dictation"]
        XCTAssertTrue(done.waitForExistence(timeout: 10), "It doesn't listen")
        RunLoop.current.run(until: Date.now + 3)
        picture("ahead-1-listening")
        // The words take a second to come in, and the pause counts from the last one.
        RunLoop.current.run(until: Date.now + 9)
        done.tap()
        XCTAssertLessThan(time("the formal words") { words() == self.formal }, 6, "The AI only started at the checkmark")

        app.buttons["tone-shorter"].tap()
        XCTAssertGreaterThan(time("the short words") { words() == "Can't come tonight, sorry." }, 4, "The stand-in is too quick to tell")
        app.buttons["tone-formal"].tap()
        XCTAssertLessThan(time("the formal words again") { words() == self.formal }, 5, "It asked for the same words again")

        // Called off halfway: nothing is typed, and the next one works.
        app.buttons["send"].tap()
        app.buttons["dictateMic"].tap()
        RunLoop.current.run(until: Date.now + 3)
        app.buttons["Cancel dictation"].tap()
        XCTAssertTrue(app.buttons["dictateMic"].waitForExistence(timeout: 5))
        app.buttons["tone-casual"].tap()
        app.buttons["dictateMic"].tap()
        XCTAssertTrue(done.waitForExistence(timeout: 10), "It doesn't listen again")
        RunLoop.current.run(until: Date.now + 2)
        done.tap()
        expect("the casual words") { words() == "Hey, can't make it tonight, sorry!" }

        // What it measured, behind the mic.
        app.buttons["dictateMic"].press(forDuration: 1.5)
        let health = app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'text '")).firstMatch
        XCTAssertTrue(health.waitForExistence(timeout: 10), "The speeds aren't shown")
        print("NOTE \(health.label)")
        picture("ahead-2-speeds")
    }

    private func shown(_ app: XCUIApplication) -> String {
        let text = app.descendants(matching: .any)["boxText"].firstMatch
        return text.exists ? text.value as? String ?? "" : ""
    }

    /// Reads every line of the voice test, with set mishearings in place of a voice and engines.
    func testVoiceTraining() {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestFakes"]
        start(app)
        let settings = app.buttons["Settings"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 20))
        settings.tap()
        let start = app.buttons["startVoiceTest"]
        open("Voice training", in: app, showing: start)
        picture("voice-1-page")
        start.tap()
        XCTAssertTrue(app.staticTexts["lineToRead"].waitForExistence(timeout: 15), "No line to read")
        RunLoop.current.run(until: Date.now + 1)
        picture("voice-2-reading")
        let result = app.staticTexts["readingResult"]
        XCTAssertTrue(result.waitForExistence(timeout: 60), "The test never finished")
        XCTAssertTrue(result.label.contains("British"), "The wrong engine won: \(result.label)")
        XCTAssertTrue(app.staticTexts["2 new words learned"].exists, "It learned something else")
        picture("voice-3-result")
        app.buttons["Done"].tap()
        let american = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Apple, American'")).firstMatch
        XCTAssertTrue(american.waitForExistence(timeout: 15), "The engines aren't listed")
        picture("voice-4-engines")
        // An engine picked by hand gets other words wrong, so other ones are learned.
        american.tap()
        expect("the American engine in use") { american.isSelected }
        // The page is on the right, with the settings beside it.
        for _ in 0..<3 {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.75))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.2)))
        }
        picture("voice-5-learned")
        XCTAssertTrue(app.staticTexts["tree"].exists || app.buttons["Forget three"].exists, "The new words aren't listed")
    }

    /// A word put right by hand after a dictation is remembered.
    func testLearningFromACorrection() {
        let app = launch([])
        let box = app.descendants(matching: .any)["demoBox"].firstMatch
        XCTAssertTrue(box.waitForExistence(timeout: 20))
        box.tap()
        showSaywell(app)
        app.buttons["tone-clean"].tap()
        app.buttons["dictateMic"].tap()
        expect("the tidied words") { (box.value as? String ?? "").contains("sorry") }
        // "Tonight" becomes "tonic", which sounds much the same.
        while (box.value as? String ?? "").contains("ton") { press("delete", in: app) }
        while (box.value as? String ?? "").last?.isLetter == true { press("delete", in: app) }
        for letter in "tonic sorry" { press(letter == " " ? "space" : String(letter), in: app) }
        expect("the new word") { (box.value as? String ?? "").lowercased().hasSuffix("tonic sorry") }
        app.buttons["dictateMic"].tap()
        // Between the same words it comes out right at once.
        expect("the word right the second time") {
            let text = (box.value as? String ?? "").lowercased()
            return text.components(separatedBy: "tonic").count == 3 && !text.contains("tonight")
        }
        app.buttons["dictateMic"].press(forDuration: 1.2)
        let learned = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Learned 1'")).firstMatch
        XCTAssertTrue(learned.waitForExistence(timeout: 5), "The correction wasn't learned")
        picture("learned-1")
    }

    /// A word put right before the message is sent is learned at once: next to the same words it comes
    /// out right, and the same sentence comes out the way it was sent. The app shows it all, and forgets it.
    func testLearningFromWhatIsSent() {
        let app = launch(["-game", "-says", "he cold me about the report|he cold me about the car|he cold me about the report"])
        XCTAssertTrue(app.staticTexts["gameChat"].waitForExistence(timeout: 20))
        showSaywell(app)
        biggest(app)
        app.buttons["tone-clean"].tap()
        let (mic, send) = (app.buttons["dictateMic"], app.buttons["boxMain"])
        mic.tap()
        expect("the words as they were heard") { self.shown(app).lowercased().contains("cold me about the report") }
        while self.shown(app).lowercased().contains("co") { press("delete", in: app) }
        while self.shown(app).lowercased().hasSuffix("c") { press("delete", in: app) }
        for letter in "called me about the report" { press(letter == " " ? "space" : String(letter), in: app) }
        expect("the word put right") { self.shown(app).lowercased().hasSuffix("called me about the report") }
        let first = shown(app)
        send.tap()
        let note = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Learned “called”'")).firstMatch
        XCTAssertTrue(note.waitForExistence(timeout: 5), "It doesn't say what it learned")
        picture("learn-1-note")
        expect("an empty box") { self.shown(app).isEmpty }
        RunLoop.current.run(until: Date.now + 3)
        mic.tap()
        expect("the word right in another sentence") { self.shown(app).lowercased().contains("called me about the car") }
        picture("learn-2-right")
        send.tap()
        expect("an empty box again") { self.shown(app).isEmpty }
        RunLoop.current.run(until: Date.now + 1)
        mic.tap()
        expect("the message as it was sent before") { self.shown(app) == first }
        picture("learn-3-same")
        app.terminate()

        app.launchArguments = ["-uiTestFakes"]
        start(app)
        let settings = app.buttons["Settings"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 20))
        settings.tap()
        let learns = app.switches["Learn from what I send"]
        open("What Saywell learned", in: app, showing: learns)
        let message = app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] 'called me about the car'")).firstMatch
        XCTAssertTrue(message.waitForExistence(timeout: 5), "The message isn't in the list")
        picture("learn-4-page")
        let forget = app.buttons["Forget everything"].firstMatch
        for _ in 0..<3 where !forget.isHittable { app.swipeUp() }
        forget.tap()
        let sure = app.buttons.matching(NSPredicate(format: "label == 'Forget everything'"))
        expect("the question") { sure.count > 1 }
        // The one on the page is behind the question.
        sure.allElementsBoundByIndex.first { $0.isHittable }?.tap()
        expect("nothing left") { app.staticTexts["Nothing yet."].exists }
        XCTAssertFalse(message.exists)
    }

    /// "Macro mute, player 12": the macro lands in the box, filled in as far as it was said, and waits there.
    func testMacroByVoice() {
        let app = launch(["-game", "-macros", "-says", "macro mute player 12 30 minutes spam|macro check"])
        let (chat, sent) = (app.staticTexts["gameChat"], app.staticTexts["gameSent"])
        XCTAssertTrue(chat.waitForExistence(timeout: 20))
        showSaywell(app)
        biggest(app)
        app.buttons["dictateMic"].tap()
        expect("the command, filled in") { self.shown(app) == "/mute 12 30 spam" }
        XCTAssertEqual(chat.label, "[]", "It was typed too early")
        picture("say-1-macro")
        app.buttons["boxMain"].tap()
        expect("the command sent") { sent.label.contains("[/mute 12 30 spam]") }
        RunLoop.current.run(until: Date.now + 1)
        app.buttons["dictateMic"].tap()
        expect("the blank that is left") { self.shown(app) == "/check {player ID}" && app.buttons["boxMain"].label == "Next" }
        picture("say-2-blank")
    }

    /// What was sent or cleared can be used again, and copied to keep it.
    func testRecentMessages() {
        let app = launch(["-game"])
        let (chat, sent) = (app.staticTexts["gameChat"], app.staticTexts["gameSent"])
        XCTAssertTrue(chat.waitForExistence(timeout: 20))
        showSaywell(app)
        biggest(app)
        func write(_ first: String, _ second: String) {
            for letter in first { press(String(letter), in: app) }
            press("space", in: app)
            for letter in second { press(String(letter), in: app) }
        }
        let cards = app.staticTexts.matching(identifier: "cardText")
        func card(_ text: String) -> XCUIElement { cards.matching(NSPredicate(format: "label ==[c] %@", text)).firstMatch }

        write("on", "it")
        app.buttons["boxMain"].tap()
        expect("the message sent") { sent.label.lowercased().contains("[on it]") }
        RunLoop.current.run(until: Date.now + 1)
        write("not", "yet")
        app.buttons["boxClear"].tap()
        expect("an empty box") { self.shown(app).isEmpty }

        app.buttons["toolRecent"].tap()
        expect("both messages") { cards.count == 2 && card("on it").exists && card("not yet").exists }
        picture("recent-1-list")
        app.buttons.matching(identifier: "cardCopy").element(boundBy: 0).tap()
        app.buttons["toolClips"].tap()
        expect("the copied one under Clipboard") { card("not yet").exists && !card("on it").exists }
        app.buttons["toolRecent"].tap()
        expect("the list again") { card("on it").exists }
        card("on it").tap()
        expect("the message in the box again") { self.shown(app).lowercased() == "on it" }
        picture("recent-2-again")
        app.buttons["boxMain"].tap()
        expect("the message sent again") { sent.label.lowercased().components(separatedBy: "on it").count == 3 }
        app.buttons["toolRecent"].tap()
        expect("the same one only once") { cards.count == 2 }
        app.buttons["panelAction"].tap()
        app.buttons["panelAction"].tap()
        expect("an empty list") { cards.count == 0 }
    }

    /// Fetches the open speech engine and has it read a sentence, in the app and then inside the
    /// keyboard. It needs the internet and some minutes, so it only runs when it is asked for.
    func testOpenEngine() {
        let app = launch(["-openEngine"])
        let heard = app.staticTexts["engineHeard"]
        XCTAssertTrue(heard.waitForExistence(timeout: 900), "The engine never answered")
        XCTAssertTrue(heard.label.lowercased().contains("garage"), "The app heard: \(heard.label)")
        print("NOTE the app heard: \(heard.label)")
        let box = app.descendants(matching: .any)["demoBox"].firstMatch
        box.tap()
        showSaywell(app)
        for _ in 0..<2 where !(box.value as? String ?? "").contains("garage") {
            app.buttons["dictateMic"].tap()
            for _ in 0..<65 where (box.value as? String ?? "").count < 20 { RunLoop.current.run(until: Date.now + 1) }
        }
        print("NOTE the keyboard typed: \(box.value as? String ?? "")")
        picture("engine-1-keyboard")
        XCTAssertTrue((box.value as? String ?? "").contains("garage"), "The keyboard typed: \(box.value as? String ?? "")")
    }

    private func press(_ name: String, in app: XCUIApplication) {
        let key = app.keys.matching(NSPredicate(format: "label ==[c] %@", name)).firstMatch
        XCTAssertTrue(key.waitForExistence(timeout: 5), "No key called \(name)")
        if key.isHittable { key.tap() } else { key.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() }
    }

    /// Opens a page from Settings. A busy simulator can lose a tap, so it gets a second try.
    private func open(_ row: String, in app: XCUIApplication, showing page: XCUIElement) {
        let found = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", row)).firstMatch
        scroll(to: found, in: app)
        XCTAssertTrue(found.waitForExistence(timeout: 5), "No row called \(row)")
        for _ in 0..<2 {
            found.tap()
            if page.waitForExistence(timeout: 12) { return }
        }
        XCTFail("\(row) didn't open")
    }

    private func scroll(to row: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<3 where !row.waitForExistence(timeout: 5) {
            // The rows are on the left, and the page that is open on the right.
            (app.collectionViews.allElementsBoundByIndex.min { $0.frame.minX < $1.frame.minX } ?? app.collectionViews.firstMatch).swipeUp()
        }
    }

    /// Now and then the simulator doesn't manage to start an app. A second try tells that from an app
    /// that can't start.
    private func start(_ app: XCUIApplication) {
        XCTExpectFailure("The simulator didn't start the app at once", strict: false) { app.launch() }
        if !app.wait(for: .runningForeground, timeout: 10) { app.launch() }
    }

    private func launch(_ extra: [String]) -> XCUIApplication {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = XCUIApplication()
        app.launchArguments = ["-keyboardDemo", "-scripted"] + extra
        start(app)
        return app
    }

    private func tryEveryTone(_ app: XCUIApplication, name: String, shown: @escaping () -> String) {
        // The formal version has line breaks, which only an ordinary box keeps.
        let words = { shown().split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        showSaywell(app)
        picture("\(name)-1-keyboard")
        if app.buttons["tone-clean"].exists { app.buttons["tone-clean"].tap() }

        app.buttons["dictateMic"].tap()
        expect("the tidied words") { shown().contains("meeting tonight") && !shown().contains("the the") }
        XCTAssertFalse(shown().lowercased().hasPrefix("um"), shown())
        picture("\(name)-2-clean")

        app.buttons["tone-formal"].tap()
        expect("the formal words") { words() == self.formal }
        picture("\(name)-3-formal")

        app.buttons["tone-shorter"].tap()
        expect("the shorter words") { words() == self.shorter }

        // The exact words said, put back by the arrow.
        app.buttons["Use my exact words"].tap()
        expect("the exact words") { words() == self.said }

        // The picked tone stays on for the next dictation.
        app.buttons["tone-formal"].tap()
        app.buttons["dictateMic"].tap()
        expect("a second dictation, formal at once") { words() == "\(self.said) \(self.formal)" }

        // After typing by hand, a tone leaves the text alone.
        press("k", in: app)
        expect("a typed letter") { words().lowercased() == "\(self.said) \(self.formal)k".lowercased() }
        let typed = shown()
        app.buttons["tone-casual"].tap()
        RunLoop.current.run(until: Date.now + 1.5)
        XCTAssertEqual(shown(), typed)

        app.buttons["dictateMic"].press(forDuration: 1)
        let health = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Mic '")).firstMatch
        XCTAssertTrue(health.waitForExistence(timeout: 30), "Didn't see the health line")
        picture("\(name)-4-health")
        XCUIDevice.shared.orientation = .portrait
        RunLoop.current.run(until: Date.now + 2)
        picture("\(name)-5-portrait")
    }

    /// Gets from Apple's keyboard to Saywell with the globe key, if it isn't already showing.
    /// Makes the keyboard as big as it goes. It may still be sliding in, and a tap needs its button on screen.
    private func biggest(_ app: XCUIApplication) {
        let bigger = app.buttons["Bigger keyboard"]
        while bigger.waitForExistence(timeout: 2) {
            for _ in 0..<20 where !bigger.isHittable { RunLoop.current.run(until: Date.now + 0.5) }
            bigger.tap()
        }
    }

    private func showSaywell(_ app: XCUIApplication) {
        if cameUp(in: app, looks: 5) { return }
        picture("keyboard-not-found")
        let tree = XCTAttachment(string: app.debugDescription)
        tree.name = "keyboard-not-found-tree"
        tree.lifetime = .keepAlways
        add(tree)
        // The script puts Saywell in the list of keyboards. If iOS didn't take that, add it by hand.
        addInSettings()
        app.activate()
        for box in [app.textFields.firstMatch, app.textViews.firstMatch] where box.exists && box.isHittable {
            box.tap()
            break
        }
        if cameUp(in: app, looks: 5) { return }
        picture("keyboard-still-not-found")
        XCTFail("Saywell never came up.")
    }

    private func cameUp(in app: XCUIApplication, looks: Int) -> Bool {
        let mic = app.buttons["dictateMic"]
        for _ in 0..<looks {
            if mic.waitForExistence(timeout: 3) { return true }
            // iOS explains its own keyboard once, in the keys' place.
            let tip = app.buttons["Continue"].firstMatch
            if tip.exists, tip.isHittable { tip.tap() }
            for next in [app.buttons["Next keyboard"].firstMatch, app.keys["Next keyboard"].firstMatch]
            where next.exists && next.isHittable {
                next.tap()
                break
            }
        }
        return mic.waitForExistence(timeout: 3)
    }

    private func addInSettings() {
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        settings.launch()
        func tap(_ element: XCUIElement) -> Bool {
            guard element.waitForExistence(timeout: 6) else { return false }
            element.tap()
            return true
        }
        defer {
            picture("settings-keyboards")
            settings.terminate()
        }
        guard tap(settings.staticTexts["General"].firstMatch), tap(settings.staticTexts["Keyboard"].firstMatch),
            tap(settings.cells["KEYBOARDS"].firstMatch)
        else { return }
        if settings.cells["io.github.franklind10.saywell.keyboard"].firstMatch.waitForExistence(timeout: 4) { return }
        if tap(settings.cells["AddNewKeyboard"].firstMatch) { _ = tap(settings.staticTexts["Saywell"].firstMatch) }
        _ = settings.cells["io.github.franklind10.saywell.keyboard"].firstMatch.waitForExistence(timeout: 4)
    }

    private func expect(_ what: String, _ isTrue: @escaping () -> Bool) {
        // Long, because the first dictation on a slow Mac can take 20 seconds. It ends as soon as it is true.
        let deadline = Date.now + 45
        while Date.now < deadline {
            if isTrue() { return }
            RunLoop.current.run(until: Date.now + 0.3)
        }
        picture("missing")
        XCTFail("Didn't see \(what).")
    }

    private func picture(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
