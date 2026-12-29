import DictationCore
import Foundation

/// Gathers what goes into a backup, and puts it back.
extension AppModel {
    private static let switches = ["alwaysOneLine", "writesFirstInGames", "writesFirstElsewhere", "recordsFromApp", "filtersSound", "learnsFromSent"]

    func makeBackup() -> Backup {
        let (macros, tones, taken) = (MacroShelf.read(), ToneShelf.read(), DictateLink.place.readTaken())
        let came = macros.untouched.union(tones.filter { taken.tones.contains($0) }.map(\.id))
            .union(dictionary.entries.filter { taken.words.contains($0) }.map(\.id))
        var switches: [String: Bool] = [:]
        for key in Self.switches { switches[key] = DictateLink.defaults.object(forKey: key) as? Bool }
        return Backup(
            madeAt: .now, macros: macros.macros, tones: tones, words: dictionary.entries, voice: DictateLink.place.readVoice(),
            messages: DictateLink.place.readMessages(), switches: switches, engine: SpeechEngine.current.id, came: came)
    }

    /// Says what came back.
    func putBack(_ backup: Backup) async -> String {
        let taken = DictateLink.place.readTaken()
        var (macros, tones) = (MacroShelf.read(), ToneShelf.read())
        let brings = macros.bringsOwn
        let macroCount = backup.putBack(backup.macros, brings: brings, into: &macros.macros)
        let toneCount = backup.putBack(backup.tones, brings: !taken.tones.isEmpty, into: &tones, most: OwnTone.most)
        do {
            if macroCount > 0 { try DictateLink.place.writeMacros(macros) }
            if toneCount > 0 { try DictateLink.place.writeTones(tones) }
        } catch {
            return "It couldn't be saved. Is this iPad full?"
        }
        let wordCount = dictionary.putBack(backup, brings: !taken.words.isEmpty)
        let learnedCount = await voice.putBack(backup)
        var messages = DictateLink.place.readMessages()
        let messageCount = backup.messages.map { messages.takeOver($0) } ?? 0
        if messageCount > 0 { try? DictateLink.place.writeMessages(messages) }
        for key in Self.switches { if let isOn = backup.switches[key] { DictateLink.defaults.set(isOn, forKey: key) } }
        restores += 1
        func count(_ number: Int, _ one: String) -> String? { number == 0 ? nil : "\(number) \(one)\(number == 1 ? "" : "s")" }
        let parts = [count(macroCount, "macro"), count(toneCount, "tone"), count(wordCount, "word"), count(learnedCount, "learned word"), count(messageCount, "message")].compactMap { $0 }
        return parts.isEmpty ? "Everything in it was here already." : "Back again: \(parts.joined(separator: ", ")), and your settings."
    }
}
