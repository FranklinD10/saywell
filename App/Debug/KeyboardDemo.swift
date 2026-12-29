#if DEBUG
    import DictationCore
    import SwiftUI
    import UIKit

    /// Two boxes for trying the keyboard in a simulator: an ordinary one, and one that behaves
    /// like the chat of a game built with SDL. Opened with `-keyboardDemo`.
    struct KeyboardDemo: View {
        @State private var text = ""
        @State private var chat = ""
        @State private var sent: [String] = []
        private let isGame = ProcessInfo.processInfo.arguments.contains("-game")
        @FocusState private var focused: Bool
        private let triesEngine = ProcessInfo.processInfo.arguments.contains("-openEngine")
        @State private var engineHeard = ""

        init() {
            // Tells the keyboard to use a set sentence and set rewrites: a simulator has neither
            // a voice nor Apple's AI.
            DictateLink.defaults.set(ProcessInfo.processInfo.arguments.contains("-scripted"), forKey: "scripted")
            DictateLink.defaults.set(ProcessInfo.processInfo.arguments.contains("-openEngine"), forKey: "readsSound")
            DictateLink.defaults.set(UserDefaults.standard.string(forKey: "says"), forKey: "says")
            DictateLink.defaults.set(UUID().uuidString, forKey: "saysSince")
            DictateLink.defaults.set(ProcessInfo.processInfo.arguments.contains("-listens"), forKey: "listens")
            DictateLink.defaults.set(UserDefaults.standard.double(forKey: "thinks"), forKey: "thinks")
            DictateLink.defaults.set(UserDefaults.standard.double(forKey: "endsIn"), forKey: "endsIn")
            Brain.setWritesFirst(!ProcessInfo.processInfo.arguments.contains("-typesAtOnce"), inGame: true)
            Brain.setWritesFirst(ProcessInfo.processInfo.arguments.contains("-writesFirst"), inGame: false)
            // Every test starts without a message, a macro or a copied text of the one before.
            try? DictateLink.place.writeUnsent(.init(box: BoxText(), gone: nil, at: .distantPast))
            try? DictateLink.place.writeMessages(MessageMemory())
            try? DictateLink.place.writeRecents(RecentMessages())
            try? DictateLink.place.writeVoice(VoiceMemory(), .keyboard)
            MessageShelf.isOn = true
            var clips = Clips()
            if ProcessInfo.processInfo.arguments.contains("-copied") {
                clips.add("Please do these:\n1. /mute 12 30 spam\n2. /mute 45 60 insults\n`/reset 7`", at: .now)
            }
            try? DictateLink.place.writeClips(clips)
            var macros = ProcessInfo.processInfo.arguments.contains("-macros") ? Self.macros : []
            if ProcessInfo.processInfo.arguments.contains("-many") {
                macros += (1...40).map { Macro(name: "Reply number \($0)", text: "This is reply number \($0).", group: $0 < 25 ? "Replies" : "More") }
            }
            try? DictateLink.place.writeMacros(MacroList(macros))
            try? DictateLink.place.writeTones(ProcessInfo.processInfo.arguments.contains("-ownTones") ? OwnTone.ideas : [])
        }

        private static let macros = [
            Macro(name: "Greeting", text: "Hi, this is Alex. How can I help you?", group: "Messages"),
            Macro(name: "Mute", text: "/mute {player ID} {minutes: 30 | 60 | 120} {reason: spam | insults}", group: "Commands"),
            Macro(name: "Check", text: "/check {player ID}", group: "Commands"),
            Macro(name: "Both", text: "/first {player ID}\n/second {player ID}", group: "Commands"),
            Macro(name: "Reset", text: "/reset {player ID}", group: "Commands", note: "Check the ID first.", asksFirst: true),
            Macro(name: "Twice", text: "/once {player ID}\n/twice {player ID}", group: "Commands", note: "Both go together.", asksFirst: true),
        ]

        /// Fetches the open engine and has it read the sentence the script put in the shared folder.
        private func tryEngine() async {
            guard triesEngine,
                let sound = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: DictateLink.group)?
                    .appendingPathComponent("try.wav")
            else { return }
            do {
                if !OpenSpeech.isInstalled { try await OpenSpeech.download { _ in } }
                SpeechEngine.current = .cohere
                let started = Date.now
                let first = try await OpenSpeech.transcribe(fileAt: sound)
                let loaded = Date.now
                _ = try await OpenSpeech.transcribe(fileAt: sound)
                engineHeard = String(
                    format: "%@ (first %.1f s, then %.1f s)", first, loaded.timeIntervalSince(started), Date.now.timeIntervalSince(loaded))
                await OpenSpeech.letGo()
            } catch {
                engineHeard = "failed: \(error)"
            }
        }

        var body: some View {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text(isGame ? "Game chat" : "Message").font(.title2.bold())
                    Spacer()
                    // Empties the box and keeps the keyboard up, as sending a message does.
                    Button("Send") { text = "" }.buttonStyle(.borderedProminent).accessibilityIdentifier("send")
                }
                if isGame {
                    // In brackets, so that a stray space at either end shows.
                    Text(verbatim: "Sent: " + sent.map { "[\($0)]" }.joined()).accessibilityIdentifier("gameSent")
                    Text(verbatim: "[\(chat)]")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 10))
                        .accessibilityIdentifier("gameChat")
                    GameBox(chat: $chat, sent: $sent).frame(width: 1, height: 1)
                } else {
                    TextField("Message", text: $text, axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                        .font(.title3)
                        .focused($focused)
                        .accessibilityIdentifier("demoBox")
                }
                if !engineHeard.isEmpty { Text(verbatim: engineHeard).accessibilityIdentifier("engineHeard") }
                Spacer()
            }
            .task { await tryEngine() }
            .padding(24)
            .onAppear { focused = !isGame }
        }
    }

    /// The hidden box games made with SDL 2 read typing through, with the same quirks. It starts
    /// with 64 spaces so there is always something to delete, and it is never emptied, not even
    /// when a message is sent. The game only learns of typed letters, presses of backspace and
    /// Return, worked out from what changed.
    private struct GameBox: UIViewRepresentable {
        @Binding var chat: String
        @Binding var sent: [String]

        func makeUIView(context: Context) -> UITextField {
            let box = UITextField(frame: .zero)
            box.text = Coordinator.padding
            box.autocapitalizationType = .none
            box.autocorrectionType = .no
            box.isHidden = true
            box.delegate = context.coordinator
            box.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .editingChanged)
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(300))
                box.becomeFirstResponder()
            }
            return box
        }

        func updateUIView(_ box: UITextField, context: Context) {}
        func makeCoordinator() -> Coordinator { Coordinator(chat: $chat, sent: $sent) }

        @MainActor final class Coordinator: NSObject, UITextFieldDelegate {
            static let padding = String(repeating: " ", count: 64)
            private let chat: Binding<String>
            private let sent: Binding<[String]>
            private var committed = Coordinator.padding
            private var message = "" { didSet { chat.wrappedValue = message } }
            private var messages: [String] = [] { didSet { sent.wrappedValue = messages } }

            init(chat: Binding<String>, sent: Binding<[String]>) {
                self.chat = chat
                self.sent = sent
            }

            func textField(
                _ box: UITextField, shouldChangeCharactersIn range: NSRange, replacementString string: String
            ) -> Bool {
                if (box.text ?? "").count < 16 {
                    box.text = Self.padding
                    committed = Self.padding
                }
                return true
            }

            @objc func changed(_ box: UITextField) {
                let now = box.text ?? ""
                let same = now.commonPrefix(with: committed).count
                message = String(message.dropLast(committed.count - same))
                for letter in now.dropFirst(same) {
                    if letter.isNewline { send() } else { message.append(letter) }
                }
                committed = now
            }

            func textFieldShouldReturn(_ box: UITextField) -> Bool {
                send()
                return true
            }

            private func send() {
                messages.append(message)
                message = ""
            }
        }
    }
#endif
