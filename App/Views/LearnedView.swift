import DictationCore
import SwiftUI

/// What Saywell learned from the messages that were sent, and a way to throw any of it out.
struct LearnedView: View {
    @State private var isOn = MessageShelf.isOn
    @State private var messages = MessageMemory()
    @State private var names: [String] = []
    @State private var words: [Mishearing] = []
    @State private var isConfirming = false
    private static let shown = 50

    var body: some View {
        Form {
            Section {
                Toggle("Learn from what I send", isOn: $isOn).onChange(of: isOn) { _, on in MessageShelf.isOn = on }
            } footer: {
                Text("Every message you send teaches Saywell the words it misheard, the names you use and how you write. Pasted texts, macros and commands don't count. All of it stays on this iPad. Only with Gemini on, a few messages like the new one go to Google with it, and with online dictation on, the names you use.")
            }

            Section {
                LabeledContent("Messages", value: messages.count.formatted()).accessibilityIdentifier("learnedCount")
                let last = messages.unchanged()
                if last.all > 0 { LabeledContent("Sent without a change", value: "\(last.good) of the last \(last.all)") }
                LabeledContent("Misheard words", value: words.count.formatted())
                if !names.isEmpty { LabeledContent("Names you use", value: names.prefix(30).joined(separator: ", ")) }
            } header: {
                Text("So far")
            } footer: {
                Text("The misheard words are listed in Voice training, under What it learned.")
            }

            Section {
                if messages.messages.isEmpty { Text("Nothing yet.").foregroundStyle(Theme.secondary) }
                ForEach(messages.messages.suffix(Self.shown).reversed()) { one in row(one) }
            } header: {
                Text("Messages it learned from")
            } footer: {
                if messages.messages.count > Self.shown { Text("These are the last \(Self.shown) of \(messages.messages.count).") }
            }

            Section {
                Button("Forget everything", role: .destructive) { isConfirming = true }
                    .disabled(messages.messages.isEmpty && words.isEmpty)
                    .confirmationDialog("Forget everything Saywell learned from your messages?", isPresented: $isConfirming, titleVisibility: .visible) {
                        Button("Forget everything", role: .destructive) {
                            change { $0 = MessageMemory() }
                            try? DictateLink.place.writeVoice(VoiceMemory(), .keyboard)
                            Task { await load() }
                        }
                    } message: {
                        Text("The messages and the words you corrected go. What you read out in Voice training stays.")
                    }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .navigationTitle("What Saywell learned")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaPadding(.bottom, 80)
        .task { await load() }
    }

    private func row(_ one: SentMessage) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(one.sent).foregroundStyle(Theme.text)
                if let wrote = one.wrote, one.isUnchanged == false {
                    Text("Before your change: \(wrote)").font(.footnote).foregroundStyle(Theme.secondary)
                }
            }
            Spacer(minLength: 12)
            Button {
                change { $0.forget(one.id) }
            } label: {
                Image(systemName: "xmark.circle").foregroundStyle(Theme.secondary).frame(width: 44, height: 36)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Forget this message")
        }
    }

    /// Changes the list as it is now: the keyboard may have added something.
    private func change(_ change: (inout MessageMemory) -> Void) {
        var now = DictateLink.place.readMessages()
        change(&now)
        try? DictateLink.place.writeMessages(now)
        messages = now
    }

    private func load() async {
        messages = DictateLink.place.readMessages()
        words = DictateLink.place.readVoice(.keyboard).learned
        names = await MessageShelf.shared.read().language.names
    }
}
