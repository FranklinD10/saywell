import Foundation

public struct ReadingLine: Identifiable, Hashable, Sendable {
    public let id: String
    public let text: String
}

/// Lines to read out loud, so that the app can compare speech engines and learn an accent.
public struct ReadingSet: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let about: String
    public let lines: [ReadingLine]

    init(_ id: String, _ title: String, _ about: String, _ lines: [String]) {
        self.id = id
        self.title = title
        self.about = about
        // Named after the text, so that a recording still fits its line when others are added.
        self.lines = lines.map { ReadingLine(id: id + ":" + $0, text: $0) }
    }

    /// The same twenty for every engine. They hold the sounds that accents change the most.
    public static let test = ReadingSet("test", "Voice test", "20 short lines, about two minutes", [
        "Make it formal before you send it.", "I will be there in ten minutes, please wait for me.",
        "Where did you park the car last night?", "Sideload the IPA file on your iPad.", "Can you ask them to open the door?",
        "I think we should leave at three thirty.", "Thank you for your help, I really appreciate it.",
        "The police stopped us on the bridge.", "He said the price is too high for me.", "We need five more people for the job.",
        "My brother works at the hospital.", "Please bring the papers to the office tomorrow.", "I was asleep when you called me.",
        "Turn left at the next street, then go straight.", "How much did you pay for those shoes?",
        "She wants to sell the house this month.", "The weather was bad, so we stayed home.", "Give me the phone, I want to call him.",
        "That was the best meal I ever had.", "Let me know when you are ready to leave.",
    ])

    public static let practice: [ReadingSet] = [
        ReadingSet("th", "This, that and three", "Words with a th sound", [
            "I have three of them.", "They are over there.", "This one is better than that one.", "Then he went with the others.",
            "I think it is the third one.", "My mother and father are both there.", "Close your mouth.", "Take a bath first.",
            "Follow the path to the north.", "It is worth the wait.", "Nothing is free.", "He lost another tooth.",
            "Do you need anything else?", "Breathe slowly.",
        ]),
        ReadingSet("endings", "The ends of words", "Asked, desk, old, sent", [
            "I asked him twice.", "Put it on my desk.", "That is my first task.", "She sent it last week.", "It is cold outside.",
            "Hold this for me.", "My phone is old.", "He walked past the bank.", "I need a hand with this.", "The best part is next.",
            "We must find the right road.", "They helped my friend.", "Leave the box on the left side.", "I just want to rest.",
        ]),
        ReadingSet("rl", "R and L", "Formal, file, world", [
            "This is a formal letter.", "He is my former boss.", "That is not normal.", "This is the final price.",
            "He is a local driver.", "Open the file on your tablet.", "There was a fire last night.", "What in the world is that?",
            "I forgot the word.", "Call me later.", "The road is clear.", "Pull the door, do not push it.", "Are you really sure?",
            "All of the girls left early.",
        ]),
        ReadingSet("vowels", "Long and short sounds", "Leave and live, full and fool", [
            "I live here, but I leave tomorrow.", "The ship is full.", "He bought a sheep.", "Sit down, this is your seat.",
            "That shirt is cheap.", "Get out of bed.", "It is a bad idea.", "A bird is on the board.", "My heart was beating fast.",
            "It is too hot for a hat.", "He was hurt on the job.", "Don't be a fool.", "We went to the pool.", "I walk to work every day.",
            "The cat was caught.", "Which watch do you want?",
        ]),
        ReadingSet("messages", "Everyday messages", "What people send each other", [
            "Good evening everyone, how are you doing?", "I am on my way now.", "Sorry, I can't make it tonight.",
            "Where are you? We have been waiting for you.", "Please call me when you get this message.", "What time does it start?",
            "I will send you the money tomorrow.", "Can you pick me up from work?", "Let me think about it and get back to you.",
            "That sounds good to me.", "Who told you that?", "I did not understand what you said.", "Tell him to come and see me.",
            "We should talk about this in person.", "I am sorry for the late reply.", "Is there anything I can do to help?",
        ]),
        ReadingSet("numbers", "Numbers, times and money", "Thirteen or thirty, half past five", [
            "It costs fifty dollars.", "It costs fifteen dollars.", "Meet me at a quarter to eight.", "My number ends in four seven two.",
            "There are thirteen of us.", "There are thirty of us.", "I was born in nineteen ninety.", "The first of August is a Monday.",
            "Give me two hundred and fifty.", "We won by three goals.", "Wake me up at half past five.", "It is about six miles from here.",
            "I need eighteen more.", "I need eighty more.",
        ]),
        ReadingSet("apps", "Phones and apps", "Upload, password, settings", [
            "Upload the video to YouTube.", "Send me the link on WhatsApp.", "I forgot my password.", "Turn on the Wi-Fi.",
            "Open the settings and tap on general.", "The app keeps crashing.", "Take a screenshot and send it to me.",
            "Download the latest version.", "Charge your phone tonight.", "The internet is very slow today.", "Share your screen with me.",
            "I will send you an email.", "Restart the server.", "Join the voice chat.",
        ]),
    ]

    /// The sentences the user sends most, which matter more than any others.
    public static func messages(_ texts: [String]) -> ReadingSet? {
        var lines: [String] = []
        for text in texts {
            for part in text.split(whereSeparator: { ".?!\n".contains($0) }) {
                let line = part.trimmingCharacters(in: .whitespaces)
                guard (4...14).contains(TextStats.words(line).count), !line.contains(where: { $0.isNumber || "{}/#".contains($0) }) else { continue }
                let whole = line.prefix(1).uppercased() + line.dropFirst() + "."
                if !lines.contains(whole) { lines.append(whole) }
            }
        }
        return lines.count < 3 ? nil : ReadingSet("messages", "Your own messages", "From your macros and what you send", Array(lines.prefix(40)))
    }

    /// A line for each word in the user's own dictionary.
    public static func own(_ words: [String]) -> ReadingSet? {
        guard !words.isEmpty else { return nil }
        return ReadingSet("own", "Your own words", "From your dictionary", words.flatMap { ["This is about \($0).", "\($0) is what I said."] })
    }
}
