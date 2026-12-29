import DictationCore
import Foundation
import Testing

/// Tones and words that come inside a copy of the app.
@Suite struct SuppliedTests {
    private func tone(_ number: Int, _ how: String = "Short.") -> OwnTone {
        OwnTone(id: UUID(uuidString: "00000000-0000-0000-0000-00000000000\(number)")!, name: "Tone \(number)", how: how)
    }

    @Test func theyComeInOnce() {
        var (taken, mine): ([OwnTone], [OwnTone]) = ([], [tone(1)])
        let new1 = Supplied.add([tone(2)], taken: &taken, to: &mine)
        #expect(new1)
        #expect(mine == [tone(1), tone(2)])
        let new2 = Supplied.add([tone(2)], taken: &taken, to: &mine)
        #expect(!new2)
        mine.removeLast()
        let new3 = Supplied.add([tone(2)], taken: &taken, to: &mine)
        #expect(!new3)
        #expect(mine == [tone(1)])
    }

    @Test func aCorrectedOneReplacesOnlyWhatTheUserLeftAlone() {
        var (taken, mine): ([OwnTone], [OwnTone]) = ([], [])
        _ = Supplied.add([tone(1), tone(2)], taken: &taken, to: &mine)
        mine[1].how = "Mine now."
        let new4 = Supplied.add([tone(1, "Better."), tone(2, "Better.")], taken: &taken, to: &mine)
        #expect(new4)
        #expect(mine.map(\.how) == ["Better.", "Mine now."])
    }

    @Test func oneThatIsNoLongerSuppliedGoesUnlessTheUserChangedIt() {
        var (taken, mine): ([OwnTone], [OwnTone]) = ([], [tone(9)])
        _ = Supplied.add([tone(1), tone(2), tone(3)], taken: &taken, to: &mine)
        mine[2].how = "Mine now."
        // A copy without any leaves everything as it is.
        let nothing = Supplied.add([], taken: &taken, to: &mine)
        #expect(!nothing)
        #expect(mine.count == 4)
        let fewer = Supplied.add([tone(3)], taken: &taken, to: &mine)
        #expect(fewer)
        #expect(mine == [tone(9), tone(2, "Mine now."), tone(3)])
        let again = Supplied.add([tone(3)], taken: &taken, to: &mine)
        #expect(!again)
    }

    @Test func oneThatDoesNotFitWaitsForRoom() {
        var (taken, mine): ([OwnTone], [OwnTone]) = ([], (1...6).map { tone($0) })
        let new5 = Supplied.add([tone(7)], taken: &taken, to: &mine, most: 6)
        #expect(!new5)
        #expect(mine.count == 6)
        mine.removeFirst()
        let new6 = Supplied.add([tone(7)], taken: &taken, to: &mine, most: 6)
        #expect(new6)
        #expect(mine.last == tone(7))
    }

    @Test func theKeyboardUsesWordsTheAppHasNotTakenYet() {
        let (one, two) = (DictionaryEntry(term: "Saywell", heardAs: ["say well"]), DictionaryEntry(term: "FrApps", heardAs: ["fr apps"]))
        #expect(Supplied.waiting([one, two], taken: [], in: []) == [one, two])
        #expect(Supplied.waiting([one, two], taken: [one], in: []) == [two])
        #expect(Supplied.waiting([one, two], taken: [one, two], in: [one]) == [])
    }

    /// The files are written by hand or by a script, so their shape has to stay as it is.
    @Test func theFilesKeepTheirShape() throws {
        let id = "00000000-0000-0000-0000-000000000001"
        let tones = #"[{"id":"\#(id)","name":"Calm","how":"Calm and polite.","said":"wait","written":"Please wait."}]"#
        #expect(try JSONDecoder().decode([OwnTone].self, from: Data(tones.utf8)).first?.ready?.name == "Calm")
        let words = #"[{"id":"\#(id)","term":"Saywell","heardAs":["say well"]}]"#
        let entries = try JSONDecoder().decode([DictionaryEntry].self, from: Data(words.utf8))
        #expect(PersonalDictionary(entries: entries).apply(to: "open say well") == "open Saywell")
    }
}
