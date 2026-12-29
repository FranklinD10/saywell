import DictationCore
import SwiftUI

/// Where Saywell learns how its user speaks: the voice test, more lines to read, and the words it
/// has learned so far.
struct VoiceView: View {
    let model: AppModel
    @State private var reader: LineReader?
    @State private var confirmingDelete = false

    private var voice: VoiceModel { model.voice }

    var body: some View {
        Form {
            if DictateLink.link == nil {
                Section {
                    Label(
                        "The way this app was installed keeps it apart from its keyboard, so the keyboard can't use what is learned here. It still learns from the words you correct while typing.",
                        systemImage: "exclamationmark.triangle.fill"
                    )
                    .font(.footnote)
                }
            }
            test
            openEngine
            practice
            learned
            recordings
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .safeAreaPadding(.bottom, 80)
        .onAppear { voice.refresh() }
        .onChange(of: voice.openEngineWaits, initial: true) { _, waits in
            if waits { Task { await voice.tryOpenEngine() } }
        }
        .fullScreenCover(item: $reader) { reader in
            ReadingView(reader: reader, voice: voice) { next in
                self.reader = nil
                guard let next else { return }
                // One cover has to go before the next one can come.
                Task {
                    try? await Task.sleep(for: .milliseconds(500))
                    read(next)
                }
            }
        }
        .confirmationDialog("Delete every recording of your voice?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete recordings", role: .destructive) { voice.deleteRecordings() }
        } message: {
            Text("What Saywell learned from them goes too. Words learned while you type stay.")
        }
    }

    private func read(_ set: ReadingSet) {
        guard voice.progress == nil else { return }
        reader = LineReader(set: set, voice: voice, bridge: model.bridge, isScripted: model.usesFakes)
    }

    // MARK: The voice test

    private var test: some View {
        Section {
            VStack(alignment: .leading, spacing: 14) {
                Text("Teach Saywell your voice")
                    .font(Theme.display(24, weight: .bold))
                    .foregroundStyle(Theme.text)
                Text(testAbout).foregroundStyle(Theme.secondary)
                if let progress = voice.progress {
                    WorkingRow(progress: progress)
                } else {
                    Button {
                        read(.test)
                    } label: {
                        Label(testButton, systemImage: "mic.fill")
                            .font(.headline)
                            .foregroundStyle(Theme.onAccent)
                            .padding(.horizontal, 20)
                            .frame(minHeight: 48)
                            .background(Theme.accent, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("startVoiceTest")
                }
            }
            .padding(.vertical, 6)
            ForEach(voice.scores, id: \.engine) { score in
                if let engine = SpeechEngine(id: score.engine) {
                    EngineRow(engine: engine, score: score, isInUse: engine == voice.engine) {
                        Task { await voice.use(engine) }
                    }
                    .disabled(voice.progress != nil)
                }
            }
        } header: {
            Text("Voice test")
        } footer: {
            if !voice.scores.isEmpty {
                Text("The one with the tick does all the listening. Tap another to use that instead.")
            }
        }
    }

    private var testAbout: String {
        guard let score = voice.score(of: voice.engine), let engine = SpeechEngine(id: score.engine) else {
            return "Read 20 short lines out loud, the way you normally talk. Saywell then finds out which speech engine understands you best and uses that one."
        }
        let isBest = voice.scores.first?.engine == score.engine
        return (isBest ? "\(engine.title) understands you best" : "You picked \(engine.title)") + ": \(score.right) of \(score.words) words right."
    }

    private var testButton: String {
        let (done, all) = (voice.count(of: .test), ReadingSet.test.lines.count)
        if done == 0 { return "Start the voice test" }
        return done < all ? "Go on from line \(done + 1)" : "Read the lines again"
    }

    // MARK: The open engine

    private var openEngine: some View {
        Section {
            if let download = voice.download {
                VStack(alignment: .leading, spacing: 8) {
                    ProgressView(value: download).tint(Theme.accent)
                    HStack {
                        Text("Downloading. Keep Saywell open.").font(.subheadline).foregroundStyle(Theme.secondary)
                        Spacer(minLength: 12)
                        Button("Stop") { voice.stopDownload() }
                    }
                }
                .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
                .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
            } else if voice.hasOpenEngine {
                LabeledContent("Cohere", value: "On this device, \(OpenSpeech.size)")
                Button("Remove it", role: .destructive) { Task { await voice.removeOpenEngine() } }.disabled(voice.progress != nil)
            } else {
                Button {
                    voice.addOpenEngine()
                } label: {
                    LabeledContent {
                        Text(OpenSpeech.size)
                    } label: {
                        Label("Add Cohere to the test", systemImage: "arrow.down.circle")
                    }
                }
                .disabled(voice.progress != nil)
                .accessibilityIdentifier("addOpenEngine")
                if voice.downloadFailed {
                    Text("The download stopped. Check the internet connection and try again: it goes on where it was.")
                        .font(.footnote).foregroundStyle(Theme.secondary)
                }
            }
        } header: {
            Text("One more engine")
        } footer: {
            Text("A free engine that isn't Apple's and can be better with some accents. It runs on this device too, so your voice still isn't sent anywhere. While Saywell records in the background for the keyboard, Apple's does the listening.")
        }
    }

    // MARK: More lines

    private var practice: some View {
        Section {
            ForEach(voice.sets) { set in
                let done = voice.count(of: set)
                Button {
                    read(set)
                } label: {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(set.title).foregroundStyle(Theme.text)
                            Text(set.about).font(.caption).foregroundStyle(Theme.secondary)
                        }
                        Spacer(minLength: 12)
                        if done == set.lines.count {
                            if let score = voice.score(of: set) {
                                Text("\(score.right) of \(score.words) words").font(.subheadline).foregroundStyle(Theme.secondary)
                            }
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.accentText).accessibilityLabel("Read")
                        } else {
                            Text(done == 0 ? "\(set.lines.count) lines" : "\(done) of \(set.lines.count)")
                                .font(.subheadline).foregroundStyle(Theme.secondary)
                            Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(Theme.secondary).accessibilityHidden(true)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(voice.progress != nil)
            }
        } header: {
            Text("More lines to read")
        } footer: {
            Text("Each set has sounds that accents change. The more you read, the more words Saywell gets right for you.")
        }
    }

    // MARK: What it learned

    private var learned: some View {
        Section {
            if voice.learned.isEmpty {
                Text("Nothing yet.").foregroundStyle(Theme.secondary)
            }
            ForEach(voice.learned) { one in
                HStack(spacing: 10) {
                    Text(one.heard).foregroundStyle(Theme.secondary)
                    Image(systemName: "arrow.right").font(.footnote).foregroundStyle(Theme.secondary).accessibilityLabel("means")
                    Text(one.meant).fontWeight(.semibold).foregroundStyle(Theme.text)
                    Spacer(minLength: 12)
                    Button {
                        voice.forget(one)
                    } label: {
                        Image(systemName: "xmark.circle").foregroundStyle(Theme.secondary).frame(width: 44, height: 36)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Forget \(one.meant)")
                }
                .accessibilityElement(children: .combine)
            }
        } header: {
            Text("What it learned")
        } footer: {
            Text("On the left what comes out, on the right what you say. Saywell looks at the words around it before it changes one. This list also grows when you correct a word before you send the message.")
        }
    }

    // MARK: Recordings

    private var recordings: some View {
        Section {
            LabeledContent("Lines recorded", value: voice.recordingCount.formatted())
            if voice.recordingCount > 0 {
                Button("Delete recordings", role: .destructive) { confirmingDelete = true }.disabled(voice.progress != nil)
            }
        } header: {
            Text("Your recordings")
        } footer: {
            Text("They stay on this device and are only used here. Nobody can train a speech engine for one person on an iPad, so Saywell picks the best one and then fixes the words it still gets wrong for you.")
        }
    }
}

private struct EngineRow: View {
    let engine: SpeechEngine
    let score: EngineScore
    let isInUse: Bool
    let use: () -> Void

    var body: some View {
        Button(action: use) {
            HStack(spacing: 12) {
                Image(systemName: isInUse ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isInUse ? Theme.accentText : Theme.secondary)
                    .accessibilityHidden(true)
                Text(engine.title).foregroundStyle(Theme.text)
                Spacer(minLength: 12)
                Text(score.mistakes == 0 ? "No mistakes" : (score.mistakes == 1 ? "1 mistake" : "\(score.mistakes) mistakes"))
                    .foregroundStyle(Theme.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isInUse ? .isSelected : [])
    }
}

/// What the engines are busy with.
struct WorkingRow: View {
    let progress: VoiceModel.Progress

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1))).tint(Theme.accent)
            Text(progress.what).font(.subheadline).foregroundStyle(Theme.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}
