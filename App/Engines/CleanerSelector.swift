import DictationCore

/// Picks the AI that tidies a dictation made in the app: the user's choice, else Apple's.
@MainActor
final class CleanerSelector {
    private let apple = AppleCleaner()

    /// The one to use now. With none, the plain rules tidy the transcript.
    func current() -> (any Cleaner)? {
        if let gemini = Brain.geminiClient() { return gemini }
        return AppleCleaner.isAvailable ? apple : nil
    }

    /// The one to try when the first fails.
    func fallback() -> (any Cleaner)? {
        Brain.geminiClient() != nil && AppleCleaner.isAvailable ? apple : nil
    }

    /// Every one that can run, for comparing them.
    func available() -> [any Cleaner] {
        var all: [any Cleaner] = []
        if let gemini = Brain.geminiClient() { all.append(gemini) }
        if AppleCleaner.isAvailable { all.append(apple) }
        return all
    }
}
