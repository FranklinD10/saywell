import CoreGraphics
import Foundation
import Testing
@testable import DictationCore

@Suite struct ToneTests {
    @Test func onlyCleanNeedsNoRewrite() {
        #expect(Tone.allCases.filter { $0.style == nil } == [.clean, .exact])
        #expect(Tone.formal.working == "Making it formal")
        #expect(Tone.clean.working == "Tidying up")
    }

    @Test func aToneThatChangesNothingIsFine() {
        #expect(Rewrite.acceptTone(original: "Good morning.", rewritten: "Good morning.", style: .formal) == "Good morning.")
        #expect(Rewrite.acceptTone(original: "hey whats up", rewritten: "Hello, how are you?", style: .formal) == "Hello, how are you?")
        #expect(Rewrite.acceptTone(original: "Thanks a lot", rewritten: "Thanks a lot", style: .shorter) == nil)
        #expect(Rewrite.acceptTone(original: "see you", rewritten: "Sure! Here it is: see you", style: .casual) == nil)
    }

    @Test func textAtTheCursorCanBeSwapped() {
        var typed = TypedText(" See you soon.")
        let check1 = typed.isStillThere(before: "Hello. See you soon.")
        #expect(check1)
        let check2 = typed.isStillThere(before: "Hello. See you soon. Bye")
        #expect(!check2)
    }

    @Test func aBoxThatWasEmptiedNoLongerHoldsIt() {
        // Seen once, then the message was sent and the box is empty.
        var typed = TypedText("See you soon.")
        let check3 = typed.isStillThere(before: "See you soon.")
        #expect(check3)
        let check4 = typed.isStillThere(before: nil)
        #expect(!check4)
        let check5 = typed.isStillThere(before: "")
        #expect(!check5)
    }

    @Test func aBoxThatCannotBeReadIsTrusted() {
        var typed = TypedText("See you soon.")
        let check6 = typed.isStillThere(before: nil)
        #expect(check6)
        let check7 = typed.isStillThere(before: "")
        #expect(check7)
        // A game pads its hidden box with spaces and shows the text after them.
        let check8 = typed.isStillThere(before: String(repeating: " ", count: 64) + "See you soon.")
        #expect(check8)
        let check9 = typed.isStillThere(before: String(repeating: " ", count: 64))
        #expect(!check9)
    }

    @Test func onlyTheEndOfALongTextIsShown() {
        var typed = TypedText("I will be there at eight. Please wait for me by the gate.")
        let check10 = typed.isStillThere(before: "Please wait for me by the gate.")
        #expect(check10)
        let check11 = typed.isStillThere(before: "ate.")
        #expect(!check11)
        // Often it is only the last line, however short.
        var letter = TypedText("Good evening.\n\nI can't come tonight.\n\nThank you.")
        let check12 = letter.isStillThere(before: "Thank you.")
        #expect(check12)
        let check13 = letter.isStillThere(before: "\nThank you.")
        #expect(check13)
        let check14 = letter.isStillThere(before: "Thank you. Bye.")
        #expect(!check14)
    }

    @Test func lineBreaksBecomeSpaces() {
        #expect(OneLine.flatten("Bring:\n1. Water\n\n2. Food ") == "Bring: 1. Water 2. Food")
        #expect(OneLine.flatten("One line") == "One line")
        #expect(OneLine.looksLikeGame(before: String(repeating: " ", count: 64) + "hi"))
        #expect(!OneLine.looksLikeGame(before: "  hi"))
        #expect(!OneLine.looksLikeGame(before: nil))
    }

    @Test func theSharedFolderFollowsWhoeverSignedTheApp() {
        let base = "group.app"
        func pick(listed: [String] = [], granted: [String] = [], usable: (String) -> Bool = { _ in true }) -> String {
            AppGroup.pick(base: base, listed: listed, granted: granted, isUsable: usable)
        }
        #expect(pick() == base)
        #expect(pick(listed: ["group.app.TEAM1"]) == "group.app.TEAM1")
        #expect(pick(granted: ["group.TEAM1.app"]) == "group.TEAM1.app")
        // Ours comes first, and the order the profile lists them in doesn't matter.
        #expect(pick(granted: ["group.zebra", "group.app.T", "group.ant"]) == "group.app.T")
        #expect(pick(granted: ["group.zebra", "group.ant"]) == pick(granted: ["group.ant", "group.zebra"]))
        // Only a folder that opens will do.
        #expect(pick(listed: ["group.app.OLD"], granted: ["group.app.NEW"], usable: { $0.hasSuffix("NEW") }) == "group.app.NEW")
        // Nothing opens yet (no Full Access): keep the name it will have once it does.
        #expect(pick(granted: ["group.app.TEAM1"], usable: { _ in false }) == "group.app.TEAM1")
    }

    @Test func aSigningProfileNamesItsGroups() {
        let plist = """
            <?xml version="1.0" encoding="UTF-8"?>
            <plist version="1.0"><dict><key>Entitlements</key><dict>
            <key>com.apple.security.application-groups</key><array><string>group.app.TEAM1</string></array>
            </dict></dict></plist>
            """
        // Signed data surrounds the property list in a real profile.
        let profile = Data([0x30, 0x82, 0xff]) + Data(plist.utf8) + Data([0x00, 0xfe])
        #expect(AppGroup.granted(byProfile: profile) == ["group.app.TEAM1"])
        #expect(AppGroup.granted(byProfile: Data("nothing here".utf8)).isEmpty)
    }

    @Test func keysGrowOnAnIPad() {
        let portrait = KeyMetrics.fitting(width: 834, screen: CGSize(width: 834, height: 1194))
        let landscape = KeyMetrics.fitting(width: 1194, screen: CGSize(width: 1194, height: 834))
        #expect(portrait.rowHeight > KeyMetrics.phone.rowHeight)
        #expect(landscape.rowHeight > portrait.rowHeight)
        // The bar and the keys together leave most of a game visible.
        #expect(landscape.height + 52 < 834 * 0.45)
        let low = KeyMetrics.fitting(width: 1194, screen: CGSize(width: 1194, height: 834), size: .low)
        #expect(low.height + 52 < 834 * 0.3)
        #expect(KeyMetrics.fitting(width: 320, screen: CGSize(width: 1194, height: 834), size: .low) == .phone)
        // Floating on an iPad, and a phone on its side.
        #expect(KeyMetrics.fitting(width: 320, screen: CGSize(width: 1194, height: 834)) == .phone)
        #expect(KeyMetrics.fitting(width: 844, screen: CGSize(width: 844, height: 390)) == .phone)
    }
}

@Suite struct TabletKeysTests {
    @Test func aGlideToTheKeyBelowDrawsAWord() throws {
        let metrics = KeyMetrics.fitting(width: 1180, screen: CGSize(width: 1180, height: 820), size: .full)
        let keys = TabletKeys.rows(face: .letters, hasGlobe: true, width: 1180, margin: 3, metrics: metrics).joined()
        let o = try #require(keys.first { $0.key == .character("o") }).frame
        let k = try #require(keys.first { $0.key == .character("k") }).frame
        let down = k.midY - o.midY
        #expect(TabletKeys.isGlide(across: k.midX - o.midX, down: down, keyWidth: o.width, rowHeight: metrics.rowHeight))
        // Straight down stays a pull, also when it goes far, and so does the start of any pull.
        #expect(!TabletKeys.isGlide(across: o.width * 0.2, down: down * 1.3, keyWidth: o.width, rowHeight: metrics.rowHeight))
        #expect(!TabletKeys.isGlide(across: o.width * 0.4, down: down * 0.4, keyWidth: o.width, rowHeight: metrics.rowHeight))
    }

    @Test(arguments: [(834, 1194), (1194, 834), (1133, 744), (1366, 1024)], [KeyboardFace.letters, .numbers, .symbols])
    func everyRowFillsTheWidth(screen: (Int, Int), face: KeyboardFace) {
        for (size, hasGlobe) in [(KeyboardSize.full, true), (.low, false)] {
            let metrics = KeyMetrics.fitting(width: CGFloat(screen.0), screen: CGSize(width: screen.0, height: screen.1), size: size)
            let rows = TabletKeys.rows(face: face, hasGlobe: hasGlobe, width: CGFloat(screen.0), margin: 3, metrics: metrics)
            #expect(rows.count == 4)
            for row in rows {
                #expect(abs(row[row.count - 1].frame.maxX - CGFloat(screen.0 - 3)) < 0.01)
                for (left, right) in zip(row, row.dropFirst()) {
                    #expect(abs(right.frame.minX - left.frame.maxX - metrics.keyGap) < 0.01)
                }
                #expect(row.allSatisfy { $0.frame.width >= 44 && $0.frame.maxY <= metrics.height })
            }
            #expect(rows.joined().contains { $0.key == .globe } == hasGlobe)
        }
    }

    @Test func keysAreWhereAnIPadHasThem() throws {
        let metrics = KeyMetrics.fitting(width: 1194, screen: CGSize(width: 1194, height: 834))
        let rows = TabletKeys.rows(face: .letters, hasGlobe: true, width: 1194, margin: 3, metrics: metrics)
        #expect(rows.map { $0[$0.count - 1].key } == [.delete, .ret, .shift, .hide])
        #expect(rows[2][0].key == .shift)
        let space = try #require(rows[3].first { $0.key == .space })
        #expect(space.frame.width > 500)
        #expect(Set(rows.joined().map(\.key).compactMap { if case .character(let text) = $0 { text } else { nil } }).count == 28)
    }

    @Test func pullingDownTypesNumbers() {
        #expect("qwertyuiop".compactMap { TabletKeys.pulledDown(String($0)) }.joined() == "1234567890")
        #expect(TabletKeys.pulledDown(".") == "?")
        #expect(TabletKeys.pulledDown("€") == nil)
    }

    @Test func sizesGoUpAndDown() {
        #expect(KeyboardSize.full.smaller == .low && KeyboardSize.low.smaller == .bar && KeyboardSize.bar.smaller == nil)
        #expect(KeyboardSize.bar.bigger == .low && KeyboardSize.low.bigger == .full && KeyboardSize.full.bigger == nil)
    }
}

@Suite struct QuickTidyTests {
    /// Typed at once: the AI would only hand these back.
    @Test(arguments: [
        "I can't come to the meeting tonight.", "Where are you?", "Bring the car to the garage at 7.",
        "OK, see you there!", "Hey, the shop is open. Come inside.",
    ])
    func aClearMessageNeedsNoAI(text: String) { #expect(QuickTidy.isEnough(text)) }

    @Test(arguments: [
        "i can't come tonight", "I was like very tired.", "Meet me at 7, no wait, 8.", "I have two points. First the car.",
        "The the car is here.", "One. Two. Three things to do.", "", "Hello",
        String(repeating: "Please bring the big red car to me ", count: 5) + ".",
    ])
    func anythingUnclearGoesToTheAI(text: String) { #expect(!QuickTidy.isEnough(text)) }
}
