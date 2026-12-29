import DictationCore
import SwiftUI

/// A screen that opens from Settings.
enum SettingsPage: Hashable {
    case voice
    case learned
    case dictionary
    case tones
    case macros
    case brain
    case checks
    case keep
    case guide
    #if DEBUG
        case compareModels
    #endif
}

struct SettingsPageView: View {
    let model: AppModel
    let page: SettingsPage

    var body: some View {
        switch page {
        case .voice: VoiceView(model: model)
        case .learned: LearnedView()
        case .dictionary: DictionaryView(model: model)
        case .tones: TonesView()
        case .macros: MacrosView()
        case .brain: BrainView(voice: model.voice)
        case .checks: ChecksView()
        case .keep: KeepView(model: model)
        case .guide: GuideView()
        #if DEBUG
            case .compareModels: EvalView(model: model)
        #endif
        }
    }
}

struct SettingsView: View {
    let model: AppModel
    /// The page that is open, however the screen is showing it.
    @Binding var selection: SettingsPage?
    /// On two pages, the page showing on the right. Nil on one page, where a page is pushed.
    var highlighted: SettingsPage?
    @State private var confirmingClear = false
    @State private var oneLine = Brain.alwaysOneLine
    @AppStorage("recordsFromApp", store: DictateLink.defaults) private var recordsFromApp = false
    @AppStorage("filtersSound", store: DictateLink.defaults) private var filtersSound = false
    /// Watched, so that the row changes as soon as another AI is picked.
    @AppStorage("brain", store: DictateLink.defaults) private var brain = Brain.apple.rawValue
    @State private var writesInGames = Brain.writesFirst(inGame: true)
    @State private var writesElsewhere = Brain.writesFirst(inGame: false)
    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Settings").font(Theme.display(34, weight: .bold)).foregroundStyle(Theme.text)
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 4, trailing: 4))
            }

            Section {
                pageLink(.voice) { settingRow("waveform", "Voice training", value: voiceValue) }
                pageLink(.learned) { settingRow("brain", "What Saywell learned", value: MessageShelf.isOn ? "From your messages" : "Off") }
            } footer: {
                Text("Read some lines and Saywell learns your accent. It keeps learning from every message you send.")
            }

            Section {
                pageLink(.tones) { settingRow("theatermasks", "Tones", value: "Make your own") }
                pageLink(.macros) { settingRow("text.badge.star", "Macros", value: "Greetings, commands") }
            } footer: {
                Text("Macros are texts you save in advance and put in with one tap on the keyboard, or by saying \"macro\" and the name.")
            }

            Section {
                pageLink(.keep) {
                    settingRow("arrow.clockwise.circle", "Renewal and backup", value: SigningEnd.date.map { "Until \(SigningEnd.short($0))" })
                }
                pageLink(.guide) { settingRow("questionmark.circle", "Guide", value: "One page") }
            }

            Section {
                Toggle("In games", isOn: $writesInGames)
                    .onChange(of: writesInGames) { _, on in Brain.setWritesFirst(on, inGame: true) }
                Toggle("In other apps", isOn: $writesElsewhere)
                    .onChange(of: writesElsewhere) { _, on in Brain.setWritesFirst(on, inGame: false) }
            } header: {
                Text("Write in the keyboard first")
            } footer: {
                Text("The keyboard gets a box of its own. What you say or type lands there, you correct it, and it goes into the app when you tap Send.")
            }

            Section {
                pageLink(.brain) {
                    settingRow("sparkles", "AI and online dictation", value: brain == Brain.gemini.rawValue ? "Gemini" : "Apple")
                }
            } footer: {
                Text("Everything works on this iPad without internet. Gemini is optional and online, for the AI, for the dictation or for both.")
            }

            Section {
                pageLink(.dictionary) {
                    settingRow("character.book.closed", "Dictionary", value: wordCount)
                }
                Button {
                    model.onboarding.open(at: .keyboardSetup)
                } label: {
                    settingRow("keyboard", "Keyboard", value: model.onboarding.keyboardEnabled ? "On" : "Set up")
                }
                .foregroundStyle(Theme.text)
            } footer: {
                Text("The dictionary fixes names the transcriber gets wrong.")
            }

            Section {
                Toggle("Filter out the game's sound", isOn: $filtersSound)
            } footer: {
                Text("For games with loud sound or voice chat, which the mic hears too. Say the same sentence with and without it, and keep what works best. It counts when the keyboard records by itself.")
            }

            Section {
                Toggle("Record from the app", isOn: $recordsFromApp)
                    .onChange(of: recordsFromApp) { _, on in
                        Task {
                            if on { await model.bridge.startListening() } else { await model.bridge.stopListening() }
                            if on, !model.bridge.isListening { recordsFromApp = false }
                        }
                    }
                if let problem = model.bridge.problem {
                    Text(problem).font(.footnote).foregroundStyle(.red)
                }
            } footer: {
                Text("The keyboard normally records by itself. If that stops the sound of a game, turn this on and go back to the game. Saywell then records with the built-in mic while other sound keeps playing. It listens until an hour after your last dictation, and again each time you open it. iOS shows an orange dot meanwhile.")
            }

            Section {
                Toggle("Always type on one line", isOn: $oneLine)
                    .onChange(of: oneLine) { _, on in Brain.alwaysOneLine = on }
                pageLink(.checks) { settingRow("stethoscope", "Checks", value: nil) }
            } footer: {
                Text("One line suits chats where a line break sends the message. Games are spotted without this. Checks shows whether each part is working.")
            }

            #if DEBUG
                // Tools for choosing models and prompts. Debug builds only: not in TestFlight or
                // the App Store.
                Section {
                    pageLink(.compareModels) {
                        settingRow("chart.bar.xaxis", "Compare models", value: nil)
                    }
                } header: {
                    Text("Developer")
                } footer: {
                    Text("Scores each model on your test cases. Only in debug builds.")
                }
            #endif

            Section {
                Button("Set up again") { model.onboarding.open() }
            } footer: {
                Text("Goes through every setup screen again.")
            }

            Section {
                Button("Clear history", role: .destructive) { confirmingClear = true }
            } footer: {
                Text("Recordings made in the app are deleted after 7 days. The keyboard keeps no recordings. Text stays until you delete it.")
            }

            Section { MadeBy().listRowBackground(Color.clear) }
        }
        .onChange(of: model.restores) {
            oneLine = Brain.alwaysOneLine
            writesInGames = Brain.writesFirst(inGame: true)
            writesElsewhere = Brain.writesFirst(inGame: false)
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(for: SettingsPage.self) { SettingsPageView(model: model, page: $0) }
        // Room for the tab bar.
        .safeAreaPadding(.bottom, 80)
        .confirmationDialog(
            "Delete every dictation and recording?", isPresented: $confirmingClear,
            titleVisibility: .visible
        ) {
            Button("Delete everything", role: .destructive) { model.clearHistory() }
        }
    }

    /// A row that opens a page: pushed on one page, shown on the right-hand page on two, where
    /// the row of the page that is showing is tinted.
    @ViewBuilder private func pageLink(_ page: SettingsPage, @ViewBuilder label: () -> some View) -> some View {
        if let highlighted {
            Button {
                selection = page
            } label: {
                label()
            }
            .foregroundStyle(Theme.text)
            .listRowBackground(page == highlighted ? Theme.accent.opacity(0.14) : nil)
            .accessibilityAddTraits(page == highlighted ? .isSelected : [])
        } else {
            NavigationLink(value: page) { label() }
        }
    }

    private var voiceValue: String {
        let count = model.voice.learned.count
        if count > 0 { return count == 1 ? "1 word learned" : "\(count) words learned" }
        return model.voice.recordingCount == 0 ? "Start" : "Go on"
    }

    private var wordCount: String {
        let count = model.dictionary.entries.count
        return count == 1 ? "1 word" : "\(count) words"
    }

    private func settingRow(_ symbol: String, _ title: String, value: String?) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).foregroundStyle(Theme.accentText).frame(width: 22)
            Text(title)
            Spacer()
            if let value { Text(value).foregroundStyle(Theme.secondary) }
        }
    }
}
