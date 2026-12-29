import DictationCore
import TypingModel
import UIKit

/// What is asked of UITextChecker, without its tie to the main thread. For `SystemSpellChecker` only,
/// which never lets two threads ask at once.
@objc private protocol AnyThreadChecker {
    @objc(rangeOfMisspelledWordInString:range:startingAt:wrap:language:)
    func misspelled(in string: String, range: NSRange, startingAt: Int, wrap: Bool, language: String) -> NSRange
    @objc(guessesForWordRange:inString:language:)
    func guesses(range: NSRange, in string: String, language: String) -> [String]?
    @objc(completionsForPartialWordRange:inString:language:)
    func completions(range: NSRange, in string: String, language: String) -> [String]?
}

/// Apple's spell checker, in the shape the shared autocorrect rules expect. It reads its dictionaries
/// from disk, a part at a time, and any word can be the one that makes it wait there for seconds. So it
/// works on another thread, and a key waits for its answer only a moment. After that the keyboard's own
/// word list steps in, and the answer is kept for when the word comes up again.
@MainActor
struct SystemSpellChecker: @preconcurrency SpellChecking {
    private enum Question: Hashable {
        case isWord(String), guesses(String), completions(String)

        var word: String {
            switch self {
            case .isWord(let word), .guesses(let word), .completions(let word): word
            }
        }
    }

    /// An answer on its way from the other thread.
    private final class Reply: @unchecked Sendable {
        private let lock = NSLock()
        private let came = DispatchSemaphore(value: 0)
        private var words: [String]?

        func give(_ words: [String]) {
            lock.withLock { self.words = words }
            came.signal()
        }

        func wait(milliseconds: Int) -> [String]? {
            _ = came.wait(timeout: .now() + .milliseconds(milliseconds))
            return lock.withLock { words }
        }
    }

    private static let checker = UITextChecker()
    private static let queue = DispatchQueue(label: "spelling", qos: .userInteractive)
    private static var answers: [Question: [String]] = [:]
    private static var asking: Question?
    /// Called with the word when an answer came too late for the key that asked, so that the strip can
    /// still show it.
    static var cameLate: ((String) -> Void)?

    /// Names and words the user's lexicon knows, which UITextChecker doesn't.
    let known: Set<String>

    /// Has the dictionaries opened before the first word is typed.
    static func prepare() { _ = ask(.isWord("speling"), patience: 0) }

    /// nil when the answer isn't there in time.
    private static func ask(_ question: Question, patience: Int = 12) -> [String]? {
        if let answer = answers[question] { return answer }
        guard asking == nil else { return nil }
        asking = question
        let reply = Reply()
        nonisolated(unsafe) let checker = unsafeBitCast(Self.checker, to: (any AnyThreadChecker).self)
        queue.async {
            let answer = work(on: question, with: checker)
            reply.give(answer)
            Task { @MainActor in
                if asking == question { asking = nil }
                guard answers[question] == nil else { return }
                keep(answer, for: question)
                cameLate?(question.word)
            }
        }
        guard let answer = reply.wait(milliseconds: patience) else { return nil }
        asking = nil
        keep(answer, for: question)
        return answer
    }

    private static func keep(_ answer: [String], for question: Question) {
        if answers.count >= 400 { answers = [:] }
        answers[question] = answer
    }

    nonisolated private static func work(on question: Question, with checker: any AnyThreadChecker) -> [String] {
        let language = "en_US"
        func whole(_ word: String) -> NSRange { NSRange(location: 0, length: (word as NSString).length) }
        switch question {
        case .isWord(let word):
            let wrong = checker.misspelled(in: word, range: whole(word), startingAt: 0, wrap: false, language: language)
            return wrong.location == NSNotFound ? [word] : []
        case .guesses(let word): return checker.guesses(range: whole(word), in: word, language: language) ?? []
        case .completions(let word): return checker.completions(range: whole(word), in: word, language: language) ?? []
        }
    }

    func isWord(_ word: String) -> Bool {
        if known.contains(word.lowercased()) { return true }
        return Self.ask(.isWord(word)).map { !$0.isEmpty } ?? TypingAssistant.knows(word)
    }

    func guesses(for word: String) -> [String] { Self.ask(.guesses(word)) ?? [] }

    func completions(for prefix: String) -> [String] { Self.ask(.completions(prefix)) ?? [] }
}

/// What the strip above the keys offers for the word being typed.
struct Suggestions: Equatable {
    /// An emoji for the word just finished ("pizza " offers 🍕).
    var emoji: String?
    /// What was typed, shown in quotes when a correction is waiting, so it can be kept.
    var typed: String?
    /// The word that space will type: the waiting correction, shown bold.
    var correction: String?
    var others: [String] = []

    var isEmpty: Bool { typed == nil && correction == nil && others.isEmpty && emoji == nil }
}

/// The keyboard's typing smarts: text replacements, contact names, autocorrect on space and
/// the suggestions strip. English (US) only.
@MainActor
final class TypingAssistant {
    /// An autocorrection just made, so one delete can put back what was typed.
    struct Correction: Equatable {
        let original: String
        let replacement: String
        let terminator: String
    }

    private(set) var lastCorrection: Correction?
    private var replacements = TextReplacements([:])
    private var names: Set<String> = []
    private var dictionaryTerms: Set<String> = []
    /// The words of the messages this person sent.
    var own = OwnLanguage.none
    /// Words the user kept after a correction, remembered on this phone.
    private var kept: Set<String>
    private let memory: UserDefaults?
    private var checker = SystemSpellChecker(known: [])
    /// The English word model, memory-mapped (about 3.6 MB of file, little of it resident).
    private var english: EnglishTyping?
    /// Judges which of two words fits a sentence.
    var sense: WordSense { WordSense(english) }
    /// The emoji catalog, memory-mapped; read for the panel and for the strip's emoji.
    private(set) var emojiIndex: EmojiIndex?
    /// Both are read once for as long as iOS keeps the keyboard's process, and away from the keys.
    private static var library: (english: EnglishTyping?, emoji: EmojiIndex?)?
    /// Whether the keyboard's own word list has it. True as long as there is no list.
    static func knows(_ word: String) -> Bool { library?.english?.isWord(word) ?? true }
    /// Where each letter of the word being typed was tapped. Empty when the word wasn't typed
    /// here letter by letter (pasted, dictated, typed before the keyboard opened).
    private var taps: [CGPoint] = []
    private var tappedWord = ""

    init(memory: UserDefaults?) {
        self.memory = memory
        kept = Set(memory?.stringArray(forKey: "keyboard.keptWords") ?? [])
        if let library = Self.library {
            (english, emojiIndex) = library
            return
        }
        Task { [weak self] in
            let read = await Task.detached(priority: .userInitiated) { (english: EnglishTyping(), emoji: EmojiIndex()) }.value
            Self.library = read
            self?.english = read.english
            self?.emojiIndex = read.emoji
        }
    }

    /// Reads the user's text replacements and contact names. Needs no Full Access.
    func load(from controller: UIInputViewController, dictionary: PersonalDictionary?) {
        dictionaryTerms = Set((dictionary?.entries ?? []).map { $0.term.lowercased() })
        // The lexicon arrives on a background queue, so the handler is built outside the main
        // actor: a closure written here would assert it runs on the main thread, and crash.
        controller.requestSupplementaryLexicon(completion: Self.lexiconHandler { [weak self] pairs, names in
            guard let self else { return }
            self.replacements = TextReplacements(pairs)
            self.names = names
            self.checker = SystemSpellChecker(known: names.union(self.dictionaryTerms).union(self.kept))
        })
    }

    /// Splits the lexicon into text replacements and names, then hands both to `apply` on the main thread.
    nonisolated private static func lexiconHandler(
        _ apply: @escaping @MainActor ([String: String], Set<String>) -> Void
    ) -> (UILexicon) -> Void {
        { lexicon in
            var pairs: [String: String] = [:]
            var names: Set<String> = []
            for entry in lexicon.entries {
                if entry.userInput.caseInsensitiveCompare(entry.documentText) == .orderedSame {
                    names.insert(entry.documentText.lowercased())
                } else {
                    pairs[entry.userInput] = entry.documentText
                }
            }
            Task { @MainActor in apply(pairs, names) }
        }
    }

    private var protected: Set<String> { names.union(dictionaryTerms).union(kept).union(replacements.shortcuts) }

    /// The word a swipe just typed and the other readings of it, while it is still the word
    /// before the cursor: the strip offers the others, and delete takes the whole word.
    private(set) var lastSwipe: (word: String, others: [String])?

    /// Reads a swipe as a word. nil when nothing fits.
    func readSwipe(_ points: [CGPoint], times: [TimeInterval], previous: String?, keys: EnglishTyping.Keys?, capital: Bool,
                   smartQuotes: Bool) -> String? {
        guard let english, let keys else { return nil }
        let words = english.swipe(path: points, times: times, previous: previous, keys: keys, limit: 4).map { word in
            let curled = smartQuotes ? word.replacingOccurrences(of: "'", with: "’") : word
            return capital ? curled.prefix(1).uppercased() + curled.dropFirst() : curled
        }
        guard let best = words.first else { return nil }
        lastSwipe = (best, Array(words.dropFirst().prefix(3)))
        taps = []
        return best
    }

    func forgetSwipe() { lastSwipe = nil }

    /// Notes where a letter was aimed, before the letter is typed.
    func noteTap(_ point: CGPoint) { pendingTap = point }
    private var pendingTap: CGPoint?

    /// Keeps the tap list in step with the word before the cursor, after every change.
    func wordChanged(to word: String) {
        if let tap = pendingTap, word.count == tappedWord.count + 1, word.hasPrefix(tappedWord) {
            taps.append(tap)
        } else if word.count < tappedWord.count, tappedWord.hasPrefix(word) {
            taps.removeLast(min(taps.count, tappedWord.count - word.count))
        } else if word != tappedWord {
            taps = []
        }
        pendingTap = nil
        tappedWord = word
        if taps.count != word.count { taps = [] }
    }

    /// What space would turn `word` into, or nil to leave it.
    func correction(for word: String, previous: String?, keys: EnglishTyping.Keys?, smartQuotes: Bool) -> String? {
        decide(word, previous: previous, keys: keys, smartQuotes: smartQuotes).replacement
    }

    private func decide(
        _ word: String, previous: String?, keys: EnglishTyping.Keys?, smartQuotes: Bool
    ) -> (replacement: String?, readings: [String]) {
        guard !word.isEmpty else { return (nil, []) }
        if let phrase = replacements.expansion(for: word) { return (phrase, []) }
        func curled(_ text: String) -> String { smartQuotes ? text.replacingOccurrences(of: "'", with: "’") : text }
        if let contraction = Contractions.fix(word) { return (curled(contraction), []) }
        let lower = word.lowercased()
        let tail = word.dropFirst()
        guard !protected.contains(lower), !own.uses(lower), tail == tail.lowercased(), word.count >= 2,
            word.allSatisfy({ $0.isLetter })
        else { return (nil, []) }
        func shaped(_ candidate: String) -> String {
            let text = curled(candidate)
            return word.first?.isUppercase == true ? text.prefix(1).uppercased() + text.dropFirst() : text
        }
        // The model reads the taps when it has one per letter; otherwise the spell checker.
        if let english, let keys, taps.count == word.count,
            let decision = english.decide(
                typed: lower, taps: taps, previous: previous, literalIsValid: checker.isWord(word), keys: keys)
        {
            return (decision.replacement.map(shaped), decision.readings.map(shaped))
        }
        let fallback = Autocorrect(checker: checker, protected: protected).correction(for: word)
        return (fallback.map(curled), [])
    }

    func didCorrect(_ correction: Correction) {
        lastCorrection = correction
    }

    func forgetCorrection() {
        lastCorrection = nil
    }

    /// The user turned a correction down: never correct this word again.
    func keep(_ word: String) {
        let lower = word.lowercased()
        guard !lower.isEmpty, kept.insert(lower).inserted else { return }
        memory?.set(Array(kept).sorted(), forKey: "keyboard.keptWords")
        checker = SystemSpellChecker(known: names.union(dictionaryTerms).union(kept))
        lastCorrection = nil
    }

    func suggestions(
        for word: String, previous: String?, keys: EnglishTyping.Keys?, autocorrects: Bool, smartQuotes: Bool
    ) -> Suggestions {
        if let swipe = lastSwipe, swipe.word == word {
            return Suggestions(others: swipe.others)
        }
        guard !word.isEmpty else {
            // After a space: the likeliest next words.
            guard let previous, !previous.isEmpty, let english else { return Suggestions() }
            let emoji = emojiIndex?.emoji(for: previous).first
            // What this person mostly writes there comes first.
            var next = own.next(after: previous, most: 2)
            for word in english.nextWords(after: previous, limit: 3) where !next.contains(where: { $0.lowercased() == word.lowercased() }) { next.append(word) }
            return Suggestions(emoji: emoji, others: next.prefix(emoji == nil ? 3 : 2).map {
                smartQuotes ? $0.replacingOccurrences(of: "'", with: "’") : $0
            })
        }
        let capital = word.first?.isUppercase == true
        func shaped(_ candidate: String) -> String {
            capital ? candidate.prefix(1).uppercased() + candidate.dropFirst() : candidate
        }
        var seen = Set([word.lowercased()])
        var others: [String] = []
        func add(_ candidate: String) {
            guard others.count < 3, seen.insert(candidate.lowercased()).inserted else { return }
            others.append(candidate)
        }
        if autocorrects {
            let decision = decide(word, previous: previous, keys: keys, smartQuotes: smartQuotes)
            if let fix = decision.replacement {
                seen.insert(fix.lowercased())
                decision.readings.forEach(add)
                if others.isEmpty, !checker.isWord(word) { checker.guesses(for: word).prefix(3).map(shaped).forEach(add) }
                return Suggestions(typed: word, correction: fix, others: Array(others.prefix(1)))
            }
            decision.readings.prefix(1).forEach(add)
        }
        // Names first: the strip is where people pick a friend's name half typed.
        let lower = word.lowercased()
        names.filter { $0.hasPrefix(lower) && $0 != lower }.sorted().prefix(2)
            .map { $0.prefix(1).uppercased() + $0.dropFirst() }.forEach(add)
        own.completions(of: word, after: previous, most: 2).map(shaped).forEach(add)
        english?.completions(of: word, after: previous, limit: 3).map(shaped).forEach(add)
        // Apple's spell checker is slow at these, so it is only asked when nothing else is known.
        if others.isEmpty, !checker.isWord(word) { checker.guesses(for: word).map(shaped).forEach(add) }
        if others.isEmpty { checker.completions(for: word).map(shaped).forEach(add) }
        return Suggestions(others: others)
    }
}

/// The return key's label for a field, as Apple's keyboard shows it. nil is the plain return arrow.
enum ReturnKeyLabel {
    static func title(for type: UIReturnKeyType?) -> String? {
        switch type {
        case .go: "go"
        case .google, .yahoo, .search: "search"
        case .join: "join"
        case .next: "next"
        case .route: "route"
        case .send: "send"
        case .done: "done"
        case .emergencyCall: "SOS"
        case .continue: "continue"
        default: nil
        }
    }
}
