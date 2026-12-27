import XCTest

/// Uses the real keyboard in a simulator, with a set sentence in place of a voice and set
/// rewrites in place of the AI. What it proves is that the right words land in the box.
@MainActor
final class KeyboardTests: XCTestCase {
    private let formal = "Good evening. I am unable to attend the meeting tonight. I apologise."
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

    func testTonesInAGame() {
        let app = launch(["-game"])
        let chat = app.staticTexts["gameChat"]
        XCTAssertTrue(chat.waitForExistence(timeout: 20))
        tryEveryTone(app, name: "game") { chat.label }
    }

    private func launch(_ extra: [String]) -> XCUIApplication {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = XCUIApplication()
        app.launchArguments = ["-keyboardDemo", "-scripted"] + extra
        app.launch()
        return app
    }

    private func tryEveryTone(_ app: XCUIApplication, name: String, shown: @escaping () -> String) {
        showSaywell(app)
        picture("\(name)-1-keyboard")
        if app.buttons["tone-clean"].exists { app.buttons["tone-clean"].tap() }

        app.buttons["dictateMic"].tap()
        expect("the tidied words") { shown().contains("meeting tonight") && !shown().contains("the the") }
        XCTAssertFalse(shown().lowercased().hasPrefix("um"), shown())
        picture("\(name)-2-clean")

        app.buttons["tone-formal"].tap()
        expect("the formal words") { shown() == self.formal }
        picture("\(name)-3-formal")

        app.buttons["tone-shorter"].tap()
        expect("the shorter words") { shown() == self.shorter }

        // The exact words said, put back by the arrow.
        app.buttons["Use my exact words"].tap()
        expect("the exact words") { shown() == self.said }

        // The picked tone stays on for the next dictation.
        app.buttons["tone-formal"].tap()
        app.buttons["dictateMic"].tap()
        expect("a second dictation, formal at once") { shown() == "\(self.said) \(self.formal)" }

        // After typing by hand, a tone leaves the text alone.
        app.keys["k"].firstMatch.tap()
        expect("a typed letter") { shown() == "\(self.said) \(self.formal)k" || shown() == "\(self.said) \(self.formal)K" }
        let typed = shown()
        app.buttons["tone-casual"].tap()
        RunLoop.current.run(until: Date.now + 1.5)
        XCTAssertEqual(shown(), typed)

        app.buttons["dictateMic"].press(forDuration: 1)
        RunLoop.current.run(until: Date.now + 0.5)
        picture("\(name)-4-health")
        XCUIDevice.shared.orientation = .portrait
        RunLoop.current.run(until: Date.now + 2)
        picture("\(name)-5-portrait")
    }

    /// Gets from Apple's keyboard to Saywell with the globe key, if it isn't already showing.
    private func showSaywell(_ app: XCUIApplication) {
        let mic = app.buttons["dictateMic"]
        for _ in 0..<5 where !mic.waitForExistence(timeout: 5) {
            for next in [app.buttons["Next keyboard"], app.keys["Next keyboard"]] where next.exists && next.isHittable {
                next.tap()
                break
            }
        }
        if !mic.waitForExistence(timeout: 5) {
            picture("keyboard-not-found")
            XCTFail("Saywell never came up.\n\(app.debugDescription)")
        }
    }

    private func expect(_ what: String, _ isTrue: @escaping () -> Bool) {
        let deadline = Date.now + 12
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
