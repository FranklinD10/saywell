#if DEBUG
    import SwiftUI
    import UIKit

    /// Two boxes for trying the keyboard in a simulator: an ordinary one, and one that behaves
    /// like the chat of a game built with SDL. Opened with `-keyboardDemo`.
    struct KeyboardDemo: View {
        @State private var text = ""
        @State private var chat = ""
        private let isGame = ProcessInfo.processInfo.arguments.contains("-game")
        @FocusState private var focused: Bool

        init() {
            // Tells the keyboard to use a set sentence and set rewrites: a simulator has neither
            // a voice nor Apple's AI.
            DictateLink.defaults.set(ProcessInfo.processInfo.arguments.contains("-scripted"), forKey: "scripted")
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
                    Text(chat.isEmpty ? " " : chat)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 10))
                        .accessibilityIdentifier("gameChat")
                    GameBox(chat: $chat).frame(width: 1, height: 1)
                } else {
                    TextField("Message", text: $text, axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                        .font(.title3)
                        .focused($focused)
                        .accessibilityIdentifier("demoBox")
                }
                Spacer()
            }
            .padding(24)
            .onAppear { focused = !isGame }
        }
    }

    /// SDL's hidden box: padded with 64 spaces so there is always something to delete. The game
    /// only learns of typed letters and presses of backspace, worked out from what changed.
    private struct GameBox: UIViewRepresentable {
        @Binding var chat: String

        func makeUIView(context: Context) -> UITextField {
            let box = UITextField(frame: .zero)
            box.text = Coordinator.padding
            box.autocapitalizationType = .none
            box.autocorrectionType = .no
            box.isHidden = true
            box.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .editingChanged)
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(300))
                box.becomeFirstResponder()
            }
            return box
        }

        func updateUIView(_ box: UITextField, context: Context) {}
        func makeCoordinator() -> Coordinator { Coordinator(chat: $chat) }

        @MainActor final class Coordinator: NSObject {
            static let padding = String(repeating: " ", count: 64)
            private let chat: Binding<String>
            private var committed = Coordinator.padding

            init(chat: Binding<String>) { self.chat = chat }

            @objc func changed(_ box: UITextField) {
                let now = box.text ?? ""
                let same = now.commonPrefix(with: committed).count
                let backspaces = committed.count - same
                chat.wrappedValue = String(chat.wrappedValue.dropLast(backspaces)) + now.dropFirst(same)
                committed = now
                if now.count < 16 {
                    box.text = Self.padding
                    committed = Self.padding
                }
            }
        }
    }
#endif
