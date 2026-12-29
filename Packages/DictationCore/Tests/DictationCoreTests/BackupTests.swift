import DictationCore
import Foundation
import Testing

@Suite struct BackupTests {
    private let mine = Macro(name: "Mine", text: "Hello")
    private let theirs = Macro(name: "Theirs", text: "/go {player ID}")

    @Test func itComesBackAsItWas() throws {
        var voice = VoiceMemory()
        voice.learn(line: "Please send the report today", heard: "Please send the retort today")
        let backup = Backup(
            madeAt: Date(timeIntervalSince1970: 1_800_000_000), macros: [mine, theirs], tones: OwnTone.ideas,
            words: [DictionaryEntry(term: "GitHub", heardAs: ["get hub"])], voice: voice, switches: ["alwaysOneLine": true],
            engine: "apple:en-GB", came: [theirs.id])
        #expect(Backup(file: try backup.file()) == backup)
        #expect(Backup(file: Data("{\"a\": 1}".utf8)) == nil)
        #expect(Backup(file: Data()) == nil)
    }

    @Test func nothingIsTakenOutAndTheSavedOneCounts() {
        let other = Macro(name: "Other", text: "Stays")
        var changed = mine
        changed.text = "Changed since"
        let backup = Backup(madeAt: .now, macros: [mine, theirs])
        var list = [other, changed]
        #expect(backup.putBack(backup.macros, brings: false, into: &list) == 2)
        #expect(list == [other, mine, theirs])
        #expect(backup.putBack(backup.macros, brings: false, into: &list) == 0)
    }

    /// An old backup must not bring back a text that a newer copy of the app corrected or left out.
    @Test func whatCameWithTheAppIsLeftToTheApp() {
        var corrected = theirs
        corrected.text = "/go {player ID} {minutes}"
        let backup = Backup(madeAt: .now, macros: [mine, theirs], came: [theirs.id])
        var list = [corrected]
        #expect(backup.putBack(backup.macros, brings: true, into: &list) == 1)
        #expect(list == [corrected, mine])
        var without: [Macro] = []
        #expect(backup.putBack(backup.macros, brings: true, into: &without) == 1 && without == [mine])
        // A copy that brings nothing of its own gets them back.
        var empty: [Macro] = []
        #expect(backup.putBack(backup.macros, brings: false, into: &empty) == 2)
    }

    @Test func thereIsRoomForOnlySoMany() {
        let backup = Backup(madeAt: .now, tones: OwnTone.ideas)
        var tones = [OwnTone(name: "One", how: "Like this"), OwnTone(name: "Two", how: "Like that")]
        #expect(backup.putBack(backup.tones, brings: false, into: &tones, most: 4) == 2 && tones.count == 4)
    }

    @Test func aMacroListKnowsWhatCameWithTheApp() {
        var list = MacroList()
        #expect(!list.bringsOwn && list.untouched.isEmpty)
        _ = list.take([mine, theirs])
        #expect(list.bringsOwn && list.untouched == [mine.id, theirs.id])
        list.macros[0].text = "Changed"
        #expect(list.untouched == [theirs.id])
    }

    @Test func whatWasLearnedComesBackOnce() {
        var saved = VoiceMemory()
        saved.learn(line: "Please send the report today", heard: "Please send the retort today")
        #expect(!saved.mishearings.isEmpty)
        var fresh = VoiceMemory()
        #expect(fresh.takeOver(saved, known: fresh) == saved.mishearings.count)
        #expect(fresh.mishearings == saved.mishearings)
        #expect(fresh.takeOver(saved, known: fresh) == 0)
    }
}

@Suite struct RenewalTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "GMT")!
        return calendar
    }
    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2027, month: 1, day: day, hour: hour, minute: minute))!
    }

    @Test func theProfileSaysWhenItEnds() {
        let profile = """
            junk<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>ExpirationDate</key><date>2027-01-05T14:20:00Z</date></dict></plist>more junk
            """
        #expect(Renewal.end(ofProfile: Data(profile.utf8)) == at(5, 14, 20))
        #expect(Renewal.end(ofProfile: Data("nothing".utf8)) == nil)
    }

    @Test func itRemindsInTheMorning() {
        #expect(Renewal.reminders(until: at(8, 14), now: at(1, 14), calendar: calendar) == [at(6, 10), at(7, 10), at(8, 10)])
        #expect(Renewal.reminders(until: at(8, 14), now: at(7, 9), calendar: calendar) == [at(7, 10), at(8, 10)])
        // It ends before the morning of its last day.
        #expect(Renewal.reminders(until: at(8, 6), now: at(1, 6), calendar: calendar) == [at(6, 10), at(7, 10)])
        #expect(Renewal.reminders(until: at(8, 6), now: at(7, 12), calendar: calendar) == [at(8, 4)])
        #expect(Renewal.reminders(until: at(8, 6), now: at(8, 5), calendar: calendar).isEmpty)
        #expect(Renewal.reminders(until: at(8, 6), now: at(9, 5), calendar: calendar).isEmpty)
    }

    @Test func theLastTwoDaysAreSoon() {
        #expect(!Renewal.isSoon(at(8, 14), now: at(6, 13)))
        #expect(Renewal.isSoon(at(8, 14), now: at(6, 15)))
        #expect(Renewal.isSoon(at(8, 14), now: at(9, 15)))
    }
}
