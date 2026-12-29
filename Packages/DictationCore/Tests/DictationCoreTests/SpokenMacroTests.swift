import Testing

@testable import DictationCore

@Suite struct SpokenMacroTests {
    private let macros = [
        Macro(name: "Greeting", text: "Hi, how can I help you?"),
        Macro(name: "Mute player", text: "/mute {player ID} {minutes: 30 | 60 | 120} {reason: spam | insults | caps lock} (case {case ID})"),
        Macro(name: "ABC", text: "/first {player ID} 15\n/second {player ID} 60 (case {case ID})"),
        Macro(name: "Mass ABC", text: "/first {player ID} 30"), Macro(name: "Lock doors", text: "/lock {door}"), Macro(name: "Lock cars", text: "/lockcar {car ID}"),
    ]

    @Test(arguments: [
        ("Macro ABC, player 173, case 4521.", "/first 173 15\n/second 173 60 (case 4521)"),
        ("macro a b c case 4,521 player 1 7 3", "/first 173 15\n/second 173 60 (case 4521)"),
        ("Um, macro ABC 173 4521", "/first 173 15\n/second 173 60 (case 4521)"),
        ("Macro ABC", "/first {player ID} 15\n/second {player ID} 60 (case {case ID})"),
        ("Micro mass ABC player 12", "/first 12 30"),
        ("macro mute player 173 30 minutes insult case 4521", "/mute 173 30 insults (case 4521)"),
        ("Please use the macro mute, player 12 for caps lock, 60 minutes.", "/mute 12 60 caps lock (case {case ID})"),
        ("macro greeting", "Hi, how can I help you?"), ("Macro meeting greeting", nil),
        ("macro lock", nil), ("macro lock cars 5", "/lockcar 5"),
        ("Marco is at the shop", nil), ("The macro is broken", nil), ("My macro", nil), ("Player 173 is here", nil), ("macro", nil),
    ] as [(String, String?)])
    func aMacroByVoice(heard: String, text: String?) {
        let found = SpokenMacro.find(in: heard, macros: macros)
        #expect(found.map { $0.macro.filled(with: $0.answers) }.map { BoxText($0.parts.text).text } == text)
    }

    @Test func answersAreFilledInWithTheirOffers() {
        let macro = Macro(text: "/a {who} {minutes: 5 | 10} { who : x | y } {what}")
        #expect(macro.filled(with: ["who": "$1 me", "minutes": "5"]).text == "/a $1 me 5 $1 me {what}")
    }
}
