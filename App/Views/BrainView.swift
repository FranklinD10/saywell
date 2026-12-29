import DictationCore
import SwiftUI

/// Chooses who listens, and the AI that tidies what was said and changes its tone.
struct BrainView: View {
    private enum Status: Equatable {
        case none, checking
        case works(String)
        case problem(String)
    }

    let voice: VoiceModel
    @State private var choice = Brain.choice
    @State private var listensOnline = OnlineSpeech.isOn
    @State private var pasted = ""
    @State private var hasKey = GeminiKey.read() != nil
    @State private var model = Brain.geminiModel
    @State private var status = Status.none
    /// Google's own list, so that new models show up here and retired ones go.
    @State private var models = Brain.geminiModels
    @State private var typesModel = false
    @State private var typed = ""
    private static let another = "another"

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
            Section {
                Toggle("Gemini listens, online", isOn: $listensOnline).accessibilityIdentifier("listensOnline")
                    .disabled(voice.progress != nil)
                    .onChange(of: listensOnline) { _, on in Task { await voice.listenOnline(on) } }
                if listensOnline, !hasKey {
                    Text("Add your key below. Until then this iPad listens.").foregroundStyle(Theme.secondary)
                }
            } header: {
                Text("Dictation")
            } footer: {
                Text("Google's newest speech engine, with nothing to download. Your recording and the words in your dictionary are sent to Google, and the voice test sends its 20 lines too. The free plan allows about 300 dictations a day, and Google may use what you send to improve its products. Without internet, this iPad listens.")
            }
            if choice == .gemini || listensOnline { keySection }
            if choice == .gemini {
                Section {
                    Picker("Model", selection: pickedModel) {
                        Text("Smart (recommended)").tag(Gemini.defaultModel)
                        Text("Fast").tag(Gemini.quickModel)
                        ForEach(models.filter { ![Gemini.defaultModel, Gemini.quickModel].contains($0.id) }) { Text($0.name).tag($0.id) }
                        if ![Gemini.defaultModel, Gemini.quickModel].contains(model), !models.contains(where: { $0.id == model }) { Text(model).tag(model) }
                        Text("Another one…").tag(Self.another)
                    }
                    .pickerStyle(.menu)
                    .accessibilityIdentifier("geminiModel")
                    if typesModel {
                        TextField("Name of the model", text: $typed)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .accessibilityIdentifier("geminiModelName")
                            .onSubmit { useTyped() }
                        Button("Use this model") { useTyped() }.disabled(typed.isEmpty)
                    } else if !models.isEmpty, !models.contains(where: { $0.id == model }) {
                        Text("Google doesn't list this model any more. Pick another one.").font(.footnote).foregroundStyle(.red)
                    }
                } header: {
                    Text("Gemini model")
                } footer: {
                    Text("Smart thinks for a moment and understands best. When its free limit is used up, Fast takes over by itself. The others come from Google's own list, once your key is saved. With Another one you can type a name.")
                }
                .task(id: hasKey) { if hasKey, let fresh = await Brain.readGeminiModels() { models = fresh } }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .safeAreaPadding(.bottom, 80)
    }

    private var pickedModel: Binding<String> {
        Binding {
            typesModel ? Self.another : model
        } set: { id in
            typesModel = id == Self.another
            guard !typesModel else { return }
            Brain.geminiModel = id
            model = Brain.geminiModel
        }
    }

    private func useTyped() {
        Brain.geminiModel = typed
        model = Brain.geminiModel
        (typed, typesModel) = ("", false)
    }

    private var about: String {
        switch choice {
        case .apple:
            AppleCleaner.isAvailable
                ? "Private and free, and it works without internet."
                : "Apple's AI is off on this iPad. Turn on Apple Intelligence in Settings, or pick Gemini. Until then the tones are hidden, and plain rules take out ums and repeats."
        case .gemini:
            "The words you dictate are sent to Google to be tidied, with a few earlier messages like them, to show how you write. On Google's free plan, Google may use what you send to improve its products. If Gemini doesn't answer, Apple's AI is used."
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
                    if listensOnline { listensOnline = false }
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
        if hasKey, listensOnline { Task { await voice.listenOnline(true) } }
        if hasKey { check() } else { status = .problem("This iPad refused to save the key.") }
    }

    private func check() {
        guard let key = GeminiKey.read() else { return }
        let gemini = GeminiClient(key: key, model: Brain.geminiModel)
        status = .checking
        Task {
            do {
                if listensOnline {
                    // A second of silence: no words is the right answer.
                    do { _ = try await OnlineSpeech.transcribe([Int16](repeating: 0, count: 16_000)) } catch Gemini.Problem.noAnswer {}
                }
                let answer = try await gemini.rewrite("hey can u send me the address pls", style: .formal)
                status = .works(CleanupPrompt.sanitize(answer))
            } catch {
                status = .problem(Brain.message(for: error))
            }
        }
    }
}
