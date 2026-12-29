import SwiftUI

/// Everything there is to know, on one page.
struct GuideView: View {
    private let parts: [(symbol: String, title: String, text: String)] = [
        ("mic", "Speak", "Tap the mic, speak, and tap the checkmark. Clean corrects mistakes and takes out the ums. Exact leaves every word as it was heard. Formal, Casual and Shorter change how it sounds. ↶ puts back your exact words."),
        ("paperplane", "Send", "In a game your text lands in the keyboard's own box first. Correct it there, then tap Send."),
        ("text.badge.star", "Macros", "Tap Macros and pick one. Fill in each blank by typing, speaking or tapping an answer."),
        ("clock.arrow.circlepath", "Recent", "The last 20 messages you sent or cleared. Tap one to use it again. Its copy button keeps it under Clipboard."),
        ("doc.on.clipboard", "Copy and paste", "Copy takes the whole message, without selecting. Clipboard shows what you copied lately. A pin keeps it there. If a copied text has several commands, each one also gets its own card."),
        ("quote.bubble", "Say it", "End with \"make it formal\", \"make it shorter\", \"use my exact words\" or \"scratch that\". Or start with \"macro\": \"macro greeting\", or \"macro mute, player 12, 30 minutes\"."),
        ("character.book.closed", "It learns from you", "Correct a wrong word before you send, and Saywell remembers it. It also learns the names you use and how you write. Settings, What Saywell learned shows it all. Voice training finds the engine that hears you best."),
        ("speaker.slash", "The game goes silent", "Turn on Record from the app in Settings, go back to the game and try again."),
        ("arrow.up.and.down", "It covers too much", "The two arrows at the left of the bar make the keyboard smaller, down to one bar."),
        ("calendar", "Every week", "Leave your computer on now and then, so that Sideloadly can renew Saywell. Open Saywell once a week. Save a backup when you made something new."),
        ("stethoscope", "Something doesn't work", "Hold the mic for a second to see which part is off. Settings, Checks tells more."),
    ]

    var body: some View {
        Form {
            Section {
                ForEach(parts, id: \.title) { part in
                    HStack(alignment: .top, spacing: 14) {
                        Image(systemName: part.symbol).foregroundStyle(Theme.accentText).frame(width: 24)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(part.title).font(.headline).foregroundStyle(Theme.text)
                            Text(part.text).font(.subheadline).foregroundStyle(Theme.secondary)
                        }
                    }
                    .padding(.vertical, 2)
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .navigationTitle("Guide")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaPadding(.bottom, 80)
    }
}
