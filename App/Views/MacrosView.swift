import DictationCore
import SwiftUI

/// The texts the user saved in advance. The keyboard puts them into a message with one tap.
struct MacrosView: View {
    @State private var list = MacroShelf.read()
    @State private var editing: Macro?
    @State private var couldNotSave = false

    var body: some View {
        List {
            Section {
                Button { editing = Macro() } label: { Label("New macro", systemImage: "plus") }
                    .foregroundStyle(Theme.accentText)
                    .listRowBackground(Theme.surface)
            } footer: {
                Text(footer)
            }

            ForEach(list.groups, id: \.self) { group in
                Section {
                    ForEach(list.macros.filter { $0.group == group }) { macro in row(macro) { editing = macro } }
                        .onDelete { offsets in remove(offsets, in: group) }
                        .onMove { offsets, place in move(offsets, to: place, in: group) }
                } header: {
                    Text(group.isEmpty ? "Macros" : group)
                }
            }

            if !ideas.isEmpty {
                Section {
                    // A new one each time, so that an idea can be used more than once.
                    ForEach(ideas) { idea in row(idea) { editing = Macro(name: idea.name, text: idea.text) } }
                } header: {
                    Text("Ideas to start from")
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .safeAreaPadding(.bottom, 80)
        .navigationTitle("Macros")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { if !list.macros.isEmpty { EditButton() } }
        // The keyboard can save one too.
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in list = MacroShelf.read() }
        .sheet(item: $editing) { macro in
            MacroEditor(macro: macro, groups: list.groups.filter { !$0.isEmpty }) { edited in
                change { list in
                    if let index = list.macros.firstIndex(where: { $0.id == edited.id }) {
                        list.macros[index] = edited
                    } else {
                        list.macros.append(edited)
                    }
                }
            }
        }
    }

    private var footer: String {
        if couldNotSave { return "Your macros couldn't be saved. Is the iPad full?" }
        if DictateLink.link == nil {
            return "The keyboard can't see these, because it has no shared folder with the app on this iPad. Settings, Checks says more."
        }
        return "Tap the Macros button on the keyboard to use them."
    }

    private var ideas: [Macro] { Macro.ideas.filter { idea in !list.macros.contains { $0.name == idea.name } } }

    private func row(_ macro: Macro, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                Text(macro.name).foregroundStyle(Theme.text)
                Text(macro.parts.text).font(.caption).foregroundStyle(Theme.secondary).lineLimit(2)
            }
        }
        .listRowBackground(Theme.surface)
    }

    private func remove(_ offsets: IndexSet, in group: String) {
        let shown = list.macros.filter { $0.group == group }
        let gone = offsets.map { shown[$0].id }
        change { $0.macros.removeAll { gone.contains($0.id) } }
    }

    private func move(_ offsets: IndexSet, to place: Int, in group: String) {
        change { list in
            var shown = list.macros.filter { $0.group == group }
            guard shown.count >= max(place, (offsets.max() ?? 0) + 1) else { return }
            shown.move(fromOffsets: offsets, toOffset: place)
            var next = shown.makeIterator()
            list.macros = list.macros.map { $0.group == group ? next.next() ?? $0 : $0 }
        }
    }

    /// Changes the macros as they are now: the keyboard may have saved one meanwhile.
    private func change(_ edit: (inout MacroList) -> Void) {
        list = MacroShelf.read()
        edit(&list)
        do {
            try DictateLink.place.writeMacros(list)
            couldNotSave = false
        } catch {
            couldNotSave = true
        }
    }
}

private struct MacroEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var macro: Macro
    let groups: [String]
    let onSave: (Macro) -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Hi, this is {your name}. How can I help you?", text: $macro.text, axis: .vertical)
                        .lineLimit(4...14)
                        .accessibilityIdentifier("macroText")
                } header: {
                    Text("Text")
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Put braces around what changes each time, like {player ID}. The keyboard asks for it before it sends.")
                        Text("Add answers to choose from like this: {reason: spam | insults}")
                        if macro.text.hasPrefix("/"), macro.text.contains(where: \.isNewline) {
                            Text("Each line is a command of its own. In a game, Send does them one after the other.")
                        }
                        if !blanks.isEmpty { Text("Blanks: \(blanks)").foregroundStyle(Theme.accentText) }
                    }
                }
                Section {
                    TextField("Greeting", text: $macro.name).accessibilityIdentifier("macroName")
                } header: {
                    Text("Name")
                }
                Section {
                    TextField("Messages", text: $macro.group).accessibilityIdentifier("macroGroup")
                    if !groups.isEmpty {
                        Menu("Choose one you have") {
                            ForEach(groups, id: \.self) { group in Button(group) { macro.group = group } }
                        }
                    }
                } header: {
                    Text("Group")
                } footer: {
                    Text("Groups are the buttons above the macros on the keyboard. You can leave this empty.")
                }
                Section {
                    TextField("What to check before you use it", text: Binding(get: { macro.note ?? "" }, set: { macro.note = $0 }), axis: .vertical)
                        .accessibilityIdentifier("macroNote")
                    if !macro.commands.isEmpty {
                        Toggle("Ask before sending", isOn: Binding(get: { macro.asksFirst == true }, set: { macro.asksFirst = $0 }))
                    }
                } header: {
                    Text("Note")
                } footer: {
                    Text(
                        macro.commands.isEmpty
                            ? "The note is shown on its card. You can leave this empty."
                            : "The note is shown on its card. With Ask before sending, the keyboard shows the whole command and the note once more, and wants a second tap."
                    )
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle(macro.name.isEmpty ? "New macro" : macro.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if let ready = macro.ready { onSave(ready) }
                        dismiss()
                    }
                    .disabled(macro.ready == nil)
                }
            }
        }
        .tint(Theme.accentText)
    }

    private var blanks: String {
        macro.parts.answers.sorted { $0.key < $1.key }
            .map { $0.value.isEmpty ? $0.key : "\($0.key) (\($0.value.joined(separator: ", ")))" }
            .joined(separator: " · ")
    }
}
