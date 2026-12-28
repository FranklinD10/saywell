import DictationCore
import SwiftUI

/// The tones the user made, and a place to see what every tone makes of a message.
struct TonesView: View {
    @State private var tones = DictateLink.place.readTones()
    @State private var editing: OwnTone?
    @State private var couldNotSave = false
    @State private var message = ""
    @State private var tries: [Try] = []
    @State private var trying: Task<Void, Never>?

    private struct Try: Identifiable {
        let tone: Tone
        var text: String?
        var note: String
        var id: String { tone.key }
    }

    var body: some View {
        List {
            Section {
                ForEach(tones) { tone in row(tone) { editing = tone } }
                    .onDelete { offsets in
                        tones.remove(atOffsets: offsets)
                        save()
                    }
                if tones.count < OwnTone.most {
                    Button { editing = OwnTone() } label: { Label("New tone", systemImage: "plus") }
                        .foregroundStyle(Theme.accentText)
                        .listRowBackground(Theme.surface)
                }
            } header: {
                Text("Your tones")
            } footer: {
                Text(footer)
            }

            if !ideas.isEmpty, tones.count < OwnTone.most {
                Section {
                    // A new one each time, so that an idea can be used more than once.
                    ForEach(ideas) { idea in
                        row(idea) { editing = OwnTone(name: idea.name, how: idea.how, said: idea.said, written: idea.written) }
                    }
                } header: {
                    Text("Ideas to start from")
                }
            }

            Section {
                TextField("i cant come tonight tell them sorry", text: $message, axis: .vertical)
                    .lineLimit(1...6)
                    .accessibilityIdentifier("tryField")
                    .listRowBackground(Theme.surface)
                Button(trying == nil ? "Try it in every tone" : "Trying…") { tryIt() }
                    .foregroundStyle(canTry ? Theme.accentText : Theme.secondary)
                    .disabled(!canTry)
                    .listRowBackground(Theme.surface)
                ForEach(tries) { result in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(result.tone.title).font(.caption.bold()).foregroundStyle(Theme.accentText)
                            Spacer()
                            Text(result.note).font(.caption).foregroundStyle(Theme.secondary)
                        }
                        if let text = result.text { Text(text).foregroundStyle(Theme.text).textSelection(.enabled) }
                    }
                    .listRowBackground(Theme.surface)
                }
            } header: {
                Text("Try a message")
            } footer: {
                Text("Shows what each tone makes of it. Nothing is sent.")
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .safeAreaPadding(.bottom, 80)
        .navigationTitle("Tones")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editing) { tone in
            OwnToneEditor(tone: tone) { edited in
                if let index = tones.firstIndex(where: { $0.id == edited.id }) { tones[index] = edited } else { tones.append(edited) }
                save()
            }
        }
        .onDisappear { trying?.cancel() }
    }

    private var footer: String {
        if couldNotSave { return "Your tones couldn't be saved. Is the iPad full?" }
        if DictateLink.link == nil {
            return "The keyboard can't see these, because it has no shared folder with the app on this iPad. Settings, Checks says more."
        }
        return "They are next to Clean, Formal, Casual and Shorter on the keyboard. You can also say it: \u{201C}make it radio\u{201D}."
    }

    private var ideas: [OwnTone] { OwnTone.ideas.filter { idea in !tones.contains { $0.name == idea.name } } }
    private var canTry: Bool { trying == nil && !TextStats.words(message).isEmpty }

    private func row(_ tone: OwnTone, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                Text(tone.name).foregroundStyle(Theme.text)
                Text(tone.how).font(.caption).foregroundStyle(Theme.secondary).lineLimit(2)
            }
        }
        .listRowBackground(Theme.surface)
    }

    private func save() {
        do {
            try DictateLink.place.writeTones(tones)
            couldNotSave = false
        } catch {
            couldNotSave = true
        }
    }

    private func tryIt() {
        let said = message
        tries = []
        trying = Task {
            for tone in Tone.allCases + tones.map(Tone.own) {
                guard let style = tone.style, !Task.isCancelled else { continue }
                tries.append(Try(tone: tone, text: nil, note: "…"))
                let started = Date.now
                let outcome = await Rewriter.rewrite(said, style: style, isTone: true)
                let seconds = String(format: "%.1f s", Date.now.timeIntervalSince(started))
                switch outcome {
                case .done(let text, let note): tries[tries.count - 1] = Try(tone: tone, text: text, note: note ?? seconds)
                case .failed(let why): tries[tries.count - 1] = Try(tone: tone, text: nil, note: why)
                }
            }
            trying = nil
        }
    }
}

private struct OwnToneEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var tone: OwnTone
    let onSave: (OwnTone) -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Radio", text: $tone.name).accessibilityIdentifier("toneName")
                } header: {
                    Text("Name")
                } footer: {
                    Text("Up to \(OwnTone.longestName) letters. It is the button on the keyboard, and what you say after \u{201C}make it\u{201D}.")
                }
                Section {
                    TextField("Like talking on a radio: as few words as possible.", text: $tone.how, axis: .vertical)
                        .lineLimit(2...6)
                        .accessibilityIdentifier("toneHow")
                } header: {
                    Text("How it should sound")
                } footer: {
                    Text("Short and plain works best. Words it should add, such as \u{201C}sir\u{201D}, have to be in here or in the example.")
                }
                Section {
                    TextField("You say", text: $tone.said, axis: .vertical).lineLimit(1...4)
                    TextField("It writes", text: $tone.written, axis: .vertical).lineLimit(1...4)
                } header: {
                    Text("One example (helps a lot)")
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle(tone.name.isEmpty ? "New tone" : tone.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if let ready = tone.ready { onSave(ready) }
                        dismiss()
                    }
                    .disabled(tone.ready == nil)
                }
            }
        }
        .tint(Theme.accentText)
    }
}
