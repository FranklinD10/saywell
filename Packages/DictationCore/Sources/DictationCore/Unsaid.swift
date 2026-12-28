import Foundation

/// Takes out what a model adds to a message that the speaker never said: a greeting, a sign-off,
/// or a blank such as "[Your Name]" for someone to fill in. People send the text the moment it is
/// typed, so whatever is left in it gets sent.
public enum Unsaid {
    /// The answer with only what was said. nil when a blank stands inside a sentence, where it
    /// can't be taken out without breaking the message, and when nothing else is left. `mayAdd` is
    /// what a tone of the user's own asks for, such as calling people "sir".
    public static func strip(_ answer: String, original: String, mayAdd: String = "") -> String? {
        let said = Said(original)
        let known = mayAdd.isEmpty ? said : Said(original + "\n" + mayAdd)
        var text = answer.replacingOccurrences(of: "\r\n", with: "\n").trimmed
        if !said.has("subject") { text = text.changing(#"(?i)^subject:[^\n]*\n+"#, to: "") }
        if text.contains(where: \.isPicture), !known.text.contains(where: \.isPicture), !known.has("emoji", "emojis") {
            text = String(text.filter { !$0.isPicture }).changing(" {2,}", to: " ").changing(#" +(?=[.,!?\n]|$)"#, to: "").trimmed
        }
        if !said.agrees {
            let rest = text.changing(#"(?i)^(?:certainly|of course|absolutely|sure(?: thing)?|understood|noted|very well)\s*[,.!:]\s+(?=\S)"#, to: "")
            if rest != text { text = rest.prefix(1).uppercased() + rest.dropFirst() }
        }
        text = withoutOpening(text, said: known)
        guard let closed = withoutClosing(text, said: known) else { return nil }
        text = closed
        text = withoutBlankLines(text, said: said)
        guard !hasBlank(text, original: original), !TextStats.words(text).isEmpty else { return nil }
        // What the last thing taken out left hanging: "Hello," on its own.
        if text.hasSuffix(",") { text = String(text.dropLast()) + "." }
        return text
    }

    /// True when the text has a blank to fill in that the speaker didn't say or type themselves.
    public static func hasBlank(_ text: String, original: String) -> Bool {
        !blanks(in: text, said: Said(original)).isEmpty
    }

    // MARK: Blanks

    /// Bracketed or underlined blanks, and "Your Name" without brackets. That one only counts
    /// with its capitals: "What is your name?" is a real question.
    private static let blank: String = {
        let kinds = [
            #"\[[^\[\]\n]{0,60}\]"#, #"\{+[^{}\n]{0,60}\}+"#, #"<[A-Za-z][^<>\n]{0,60}>"#, #"【[^【】\n]{0,60}】"#,
            #"\((?i:your|insert|recipient|name of|enter|add)\b[^()\n]{0,50}\)"#, "_{3,}", #"\bX{2,}\b"#,
            #"\b(?:Your|Insert|(?:Recipient|Sender|Receiver|Manager)(?:['’]s)?) (?:Full |First |Last |Company |Contact )?(?:Name|Position|Title|Company|Signature|Information|Number|Date|Time)\b"#,
        ]
        return "(?:" + kinds.joined(separator: "|") + ")"
    }()

    private static func blanks(in text: String, said: Said) -> [String] {
        text.ranges(like: blank).map { String(text[$0]) }.filter { !said.text.contains($0.lowercased()) }
    }

    /// Takes out lines that only held blanks, and a blank that someone is spoken to by, as in
    /// "Thank you, [Name]."
    private static func withoutBlankLines(_ text: String, said: Said) -> String {
        guard !blanks(in: text, said: said).isEmpty else { return text }
        let lines = text.components(separatedBy: "\n").compactMap { line -> String? in
            guard !blanks(in: line, said: said).isEmpty else { return line }
            if TextStats.words(line.changing(blank, to: "")).isEmpty { return nil }
            return line.changing(#",\s*"# + blank + #"(?=\s*[,.!?]|\s*$)"#, to: "")
        }
        return lines.joined(separator: "\n").trimmed
    }

    // MARK: Greetings

    private static let name = #"[A-Z][\w'’.-]*"#

    /// "Dear Sir or Madam,", "Hello [Name]!", "Good evening." Groups: greeting, addressee, mark.
    private static let greeting: String = {
        let word = "(?i:(dear|hi|hello|hey|greetings|good (?:morning|afternoon|evening|day)|to whom it may concern))"
        let anyone = "(?i:" + addressees + ")|" + blank
        let someone = name + #"(?:\s+"# + name + "){0,2}"
        // "Good evening, sir." has a comma first. Before a name that would take in "Hello, Certainly."
        let gap = #"(?:\s*,\s*(?=(?:"# + anyone + #")\s*(?:[,.!:;]|\n|$))|\s+)"#
        return "^" + word + "(?:" + gap + "(" + anyone + "|" + someone + #"))?\s*([,.!:;]|\n|$)\s*"#
    }()
    private static let addressees =
        "sir(?: or |/)madam|ladies and gentlemen|sir|madam|there|all|everyone|everybody|team|colleagues?|folks|guys|man|bro|dude|buddy|mate|boss|chief|sis|dear"
        + "|(?:my )?(?:friends?|brothers?|sisters?)"
    private static let wellWishing =
        #"(?i)^i (?:hope|trust) (?:(?:this|my) ?(?:message|email|note|letter|text)? ?finds you|you are|you're|all is|everything is)(?: \w+)? (?:well|good|great|fine)[^.!?\n]{0,30}[.!?]\s*"#

    private static func withoutOpening(_ start: String, said: Said) -> String {
        var hello = ""
        var text = start
        if let parts = start.groups(like: greeting), let whole = parts[0], let word = parts[1] {
            text = String(start[whole.upperBound...])
            if said.greets {
                let greeting = start[word].lowercased()
                // "Good evening" for a plain "hey" may be typed at eight in the morning.
                let isOff = ["morning", "afternoon", "evening"].contains { greeting.hasSuffix($0) && !said.isAbout($0) }
                hello = (isOff ? "Hello" : String(start[word])) + String(start[word.upperBound..<whole.upperBound])
                if let who = parts[2], start[who].lowercased() != "there", !said.hasAll(String(start[who])) {
                    // A greeting was said, but not to this name.
                    let isStiff = ["dear", "to whom it may concern"].contains(greeting)
                    hello = (isStiff || isOff ? "Hello" : String(start[word])) + String(start[who.upperBound..<whole.upperBound])
                }
            } else if let who = parts[2], !TextStats.words(text).isEmpty, blanks(in: String(start[who]), said: said).isEmpty, said.hasAll(String(start[who])) {
                // Only the person was said, as in "sir the car is ready".
                hello = start[who].prefix(1).uppercased() + start[who].dropFirst() + ". "
            }
        }
        if !said.has("hope", "trust"), !said.asksHowYouAre { text = text.changing(wellWishing, to: "") }
        // The sentence that now comes first gets its capital.
        if hello.isEmpty, text != start { text = text.prefix(1).uppercased() + text.dropFirst() }
        return (hello + text).trimmed
    }

    // MARK: Sign-offs

    /// Stands before a sign-off: a new line, the end of a sentence, or nothing at all.
    private static let before = #"(?:\n\s*|(?<=[.!?…])\s+|^)"#
    private static let farewell: String = {
        let kinds = [
            "(?:with )?(?:(?:best|kind|kindest|warm|warmest) )?(?:regards|wishes)",
            "(?:yours |very )?(?:sincerely|faithfully|truly|respectfully)(?: yours)?",
            "yours", "cheers", "all the best", "best", "take care",
        ]
        return "(?i:" + kinds.joined(separator: "|") + ")"
    }()
    private static let thanks = "(?i:(?:thank you|thanks|many thanks)(?: (?:so|very) much)?(?: in advance)?)"

    /// The end of the message after a sign-off, with the name under it as a group: a blank, or a
    /// name on its own line or after a comma.
    private static let signedEnd: String = {
        let more = #"(?:[\s,]+(?:"# + blank + "|" + name + ")){0,6}"
        let kinds = [#"\s+"# + blank + more, #"\s*\n\s*"# + name + more, #"(?<=,)\s+"# + name + more]
        return "[,.!]*(" + kinds.joined(separator: "|") + #")?[.!]*\s*$"#
    }()

    private static let politeThanks =
        #"(?i:(?:thank you|thanks|(?:i|we) (?:would |really |greatly )?appreciate)(?: (?:so|very) much)?(?: for)? (?:your|the) (?:\w+ )?(?:understanding|time|patience|attention|cooperation|help|support|consideration|assistance|prompt response)[^.!?\n]{0,50})"#
    private static let lookingForward = #"(?i:(?:(?:i|we) (?:am |are )?)?look(?:ing)? forward to [^.!?\n]{1,70})"#
    private static let anyQuestions =
        #"(?i:(?:please |if you have any|should you have any)[^.!?\n]{0,60}(?:questions?|concerns?|hesitate|further (?:information|assistance))[^.!?\n]{0,60})"#

    private static let offer =
        #"(?i:(?:if (?:you need|there is|there's) (?:any|anything)[^.!?\n]{0,40})?(?:please )?(?:let me know|let us know|feel free to \w+|(?:do not|don['’]t) hesitate to \w+|contact (?:me|us)|reach out|get in touch)\b[^.!?\n]{0,70})"#
    private static let apology =
        #"(?i:(?:i|we) (?:sincerely |deeply |do )?(?:apologi[sz]e|am sorry|are sorry) for (?:any|the|this|your) (?:\w+ )?(?:inconvenience|delay|trouble|confusion)[^.!?\n]{0,50}|(?:sorry|(?:my |our )?apologies) for (?:any|the) (?:inconvenience|delay|trouble|confusion)[^.!?\n]{0,40})"#

    /// nil when a closing sentence holds something that was said in other words, so that it can
    /// neither stay nor go.
    private static func withoutClosing(_ start: String, said: Said) -> String? {
        var text = start
        // Several can follow each other: "Thank you for your time. Best regards, [Your Name]".
        for _ in 0..<4 {
            let length = text.count
            if let parts = text.groups(like: before + "(" + farewell + ")" + signedEnd), let whole = parts[0], let word = parts[1] {
                let isThanks = said.thanks && text[word].lowercased() == "cheers"
                text = cut(text, from: whole.lowerBound, wasSaid: isThanks || said.hasAny(String(text[word])), signed: parts[2], said: said)
            }
            if let parts = text.groups(like: before + "(" + thanks + ")" + signedEnd), let whole = parts[0] {
                text = cut(text, from: whole.lowerBound, wasSaid: said.thanks, signed: parts[2], said: said)
            }
            for (sentence, wasSaid) in [
                (politeThanks, said.thanks || said.asksFor(text)), (lookingForward, said.longs), (anyQuestions, said.invitesAnswer),
                (offer, said.asksToBeTold), (apology, said.isSorry),
            ] where !wasSaid {
                guard let rest = dropping(sentence, from: text, said: said) else { return nil }
                text = rest
            }
            if text.count == length { break }
        }
        return text
    }

    /// Words of the usual closings themselves. Any other word in one came from somewhere.
    private static let closingWords: Set<String> = [
        "please", "let", "me", "us", "know", "feel", "free", "contact", "hesitate", "further", "information", "assistance",
        "question", "questions", "concern", "concerns", "thank", "thanks", "appreciate", "understanding", "time", "patience",
        "attention", "cooperation", "help", "support", "consideration", "prompt", "response", "look", "looking", "forward",
        "hearing", "hear", "seeing", "reply", "soon", "you", "your", "need", "require", "have", "reach", "out", "advance",
        "anything", "any", "else", "ask", "touch", "sorry", "apologize", "apologise", "apologies", "inconvenience", "cause",
    ]

    /// Takes out the last sentence when it is this one and isn't the whole message. nil when it
    /// has words of the speaker in it.
    private static func dropping(_ sentence: String, from text: String, said: Said) -> String? {
        guard let parts = text.groups(like: before + sentence + #"[.!]?\s*$"#), let whole = parts[0] else { return text }
        let rest = kept(of: text, before: whole.lowerBound)
        let own = TextStats.contentWords(String(text[whole])).filter { !closingWords.contains($0) && said.has($0) }
        return rest == text || own.isEmpty ? rest : nil
    }

    /// Cuts a sign-off from the end. One that was said stays, without a name that wasn't.
    private static func cut(
        _ text: String, from start: String.Index, wasSaid: Bool, signed: Range<String.Index>?, said: Said
    ) -> String {
        guard wasSaid else { return kept(of: text, before: start) }
        guard let signed, !said.hasAll(String(text[signed])) else { return text }
        let rest = String(text[..<signed.lowerBound]).trimmed
        return rest.hasSuffix(",") ? String(rest.dropLast()) + "." : rest
    }

    private static func kept(of text: String, before index: String.Index) -> String {
        let rest = String(text[..<index]).trimmed
        return TextStats.words(rest).isEmpty ? text : rest
    }
}

/// What the speaker said, asked about in a few ways.
private struct Said {
    let text: String
    private let words: Set<String>
    private let opening: [String]

    init(_ original: String) {
        text = original.lowercased().replacingOccurrences(of: "\u{2019}", with: "'")
        let all = TextStats.words(original)
        words = Set(all)
        opening = Array(all.prefix(6))
    }

    func has(_ any: String...) -> Bool { any.contains(where: words.contains) }
    func hasAll(_ phrase: String) -> Bool { TextStats.words(phrase).allSatisfy(words.contains) }
    func hasAny(_ phrase: String) -> Bool {
        TextStats.words(phrase).contains { !["with", "all", "the", "yours", "very"].contains($0) && words.contains($0) }
    }

    var thanks: Bool { has("thank", "thanks", "thankful", "appreciate", "grateful", "thx", "ty") }
    func isAbout(_ time: String) -> Bool {
        has(time) || (time == "evening" && has("tonight", "tonite", "night")) || (time == "morning" && has("gm"))
    }
    /// "Can't wait to see you" is "I look forward to seeing you".
    var longs: Bool {
        has("forward") || like(#"\bcan(?:'t|not|t| not) wait\b|\b(?:see|meet) (?:you|u|ya)\b|\bhear(?:ing)? (?:back )?from (?:you|u)\b"#)
    }
    /// "Call me if there is a problem" is "Please do not hesitate to call me if there is any problem".
    var invitesAnswer: Bool {
        has("question", "questions", "concern", "concerns", "hesitate")
            || (like(#"\b(?:call|ask|tell|text|message|contact|reach|let|inform) (?:me|us)\b"#) && has("if", "any", "anything", "problem", "problems"))
    }
    /// "Tell me when you're there" is "Please let me know when you arrive".
    var asksToBeTold: Bool {
        has("know", "tell", "inform", "call", "ask", "text", "message", "contact", "reach", "update", "notify", "hear", "say", "holla", "ring", "send")
    }
    var isSorry: Bool { has("sorry", "apologize", "apologise", "apologies", "apology", "excuse", "forgive", "bad", "pardon") }
    var agrees: Bool {
        has("yes", "yeah", "yep", "yea", "ya", "yup", "sure", "ok", "okay", "course", "certainly", "absolutely", "alright", "right", "fine",
            "cool", "deal", "problem", "understood", "noted", "understand", "copy", "got", "true", "exactly", "well")
    }
    var asksHowYouAre: Bool { like(#"\bhow (?:are|r|is|have|you|u)\b (?:you|u|been|doing|everything|everybody|things|it|your|the)"#) }
    /// "Please be patient" is "Thank you for your patience".
    func asksFor(_ answer: String) -> Bool {
        let answer = answer.lowercased()
        return has("please", "pls", "plz") && ["patien", "understand", "help", "support", "cooperat", "attention"].contains { answer.contains($0) && text.contains($0) }
    }

    private func like(_ pattern: String) -> Bool { text.range(of: pattern, options: .regularExpression) != nil }

    var greets: Bool {
        if let first = opening.first, ["morning", "afternoon", "evening", "gm"].contains(first) { return true }
        if opening.contains(where: ["hi", "hey", "hello", "dear", "greetings", "yo", "hiya", "sup"].contains) { return true }
        return zip(opening, opening.dropFirst()).contains { $0 == "good" && ["morning", "afternoon", "evening", "day"].contains($1) }
    }
}

extension Character {
    /// An emoji, but not a digit or a sign that only can be drawn as one.
    fileprivate var isPicture: Bool { unicodeScalars.contains { $0.properties.isEmojiPresentation || $0.value == 0xFE0F } }
}

extension String {
    fileprivate var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }

    fileprivate func changing(_ pattern: String, to template: String) -> String {
        replacingOccurrences(of: pattern, with: template, options: .regularExpression)
    }

    fileprivate func ranges(like pattern: String) -> [Range<String.Index>] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        return regex.matches(in: self, range: NSRange(startIndex..., in: self)).compactMap { Range($0.range, in: self) }
    }

    /// The first match and each of its groups, nil for a group that took no part.
    fileprivate func groups(like pattern: String) -> [Range<String.Index>?]? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
            let match = regex.firstMatch(in: self, range: NSRange(startIndex..., in: self))
        else { return nil }
        return (0..<match.numberOfRanges).map { Range(match.range(at: $0), in: self) }
    }
}
