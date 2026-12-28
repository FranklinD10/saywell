import DictationCore
import SwiftUI

/// Chooses the AI that tidies what was said and changes its tone.
struct BrainView: View {
    private enum Status: Equatable {
        case none, checking
        case works(String)
        case problem(String)
    }

    @State private var choice = Brain.choice
    @State private var pasted = ""
    @State private var hasKey = GeminiKey.read() != nil
    @State private var model = Brain.geminiModel
    @State private var status = Status.none

    var body: some View {
        Form {
            Section {
                Picker("AI", selection: $choice) {
                    Text("Apple, on this iPad").tag(Brain.apple)
                    Text("Gemini, online").tag(Brain.gemini)
                }
                .pickerStyle(.inline)
                .labelsHidden()
                .onChange(of: choice) { _, picked in Brain.choice = picked }
            } header: {
                Text("AI for tidying and tones")
            } footer: {
                Text(about)
            }
            if choice == .gemini {
                keySection
                Section {
                    TextField(Gemini.defaultModel, text: $model)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onSubmit {
                            Brain.geminiModel = model
                            model = Brain.geminiModel
                        }
                } header: {
                    Text("Gemini model")
                } footer: {
                    Text("Leave this as it is unless Google retires the model.")
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .safeAreaPadding(.bottom, 80)
    }

    private var about: String {
        switch choice {
        case .apple:
            AppleCleaner.isAvailable
                ? "Private and free, and it works without internet."
                : "Apple's AI is off on this iPad. Turn on Apple Intelligence in Settings, or pick Gemini. Until then the tones are hidden, and plain rules take out ums and repeats."
        case .gemini:
            "The words you dictate are sent to Google to be tidied. Your recording never is. On Google's free plan, Google may use what you send to improve its products. If Gemini doesn't answer, Apple's AI is used."
        }
    }

    @ViewBuilder private var keySection: some View {
        Section {
            if hasKey {
                Label("A key is saved on this iPad", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(Theme.accentText)
                Button("Check that it works") { check() }.disabled(status == .checking)
                Button("Remove key", role: .destructive) {
                    GeminiKey.save(nil)
                    hasKey = false
                    status = .none
                }
            } else {
                SecureField("Paste your key here", text: $pasted)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("Save key") { save() }.disabled(pasted.isEmpty)
                Link("Get a free key from Google", destination: URL(string: "https://aistudio.google.com/apikey")!)
            }
            switch status {
            case .none: EmptyView()
            case .checking: ProgressView()
            case .works(let answer): Text("It works. Gemini wrote: \(answer)").font(.footnote)
            case .problem(let message): Text(message).font(.footnote).foregroundStyle(.red)
            }
        } header: {
            Text("Your Gemini key")
        } footer: {
            Text(
                DictateLink.link == nil
                    ? "The keyboard can't see this key, because the way this app was installed keeps the two apart. It will use Apple's AI."
                    : "Kept in this iPad's secure storage and sent only to Google.")
        }
    }

    private func save() {
        guard let key = Gemini.tidyKey(pasted) else {
            status = .problem("That doesn't look like a Gemini key. Copy it again from Google's page.")
            return
        }
        pasted = ""
        hasKey = GeminiKey.save(key)
        if hasKey { check() } else { status = .problem("This iPad refused to save the key.") }
    }

    private func check() {
        guard let gemini = Brain.geminiClient() else { return }
        status = .checking
        Task {
            do {
                let answer = try await gemini.rewrite("hey can u send me the address pls", style: .formal)
                status = .works(CleanupPrompt.sanitize(answer))
            } catch {
                status = .problem(Brain.message(for: error))
            }
        }
    }
}
