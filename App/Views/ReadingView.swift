import DictationCore
import SwiftUI
import UIKit

/// The whole screen for one line at a time, to be read out loud. The next line comes by itself.
struct ReadingView: View {
    let reader: LineReader
    let voice: VoiceModel
    /// Puts the page away, and opens another set when one is given.
    let close: (ReadingSet?) -> Void
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        VStack(spacing: 0) {
            top
            Spacer(minLength: 20)
            switch reader.phase {
            case .starting, .listening, .speaking, .paused: line
            case .working: working
            case .done: results
            case .failed(let message): Text(message).font(Theme.display(24)).foregroundStyle(Theme.text).multilineTextAlignment(.center)
            }
            Spacer(minLength: 20)
            controls
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background)
        .task { await reader.start() }
        .onChange(of: scenePhase) { _, phase in if phase != .active { reader.pause() } }
        // Reading takes no touches, and the screen must not go dark meanwhile.
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            reader.close()
            Task { await voice.readingEnds() }
        }
    }

    private var top: some View {
        HStack(spacing: 16) {
            Button {
                close(nil)
            } label: {
                Image(systemName: "xmark").font(.title3.bold()).foregroundStyle(Theme.text)
                    .frame(width: 48, height: 48)
                    .background(Theme.surface, in: Circle())
            }
            .accessibilityLabel("Close")
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(reader.set.title).font(.headline).foregroundStyle(Theme.text)
                    Spacer()
                    if reader.isReading {
                        Text("\(reader.index + 1) of \(reader.set.lines.count)").foregroundStyle(Theme.secondary).monospacedDigit()
                    }
                }
                ProgressView(value: reader.isReading ? Double(reader.index) : 1, total: reader.isReading ? Double(reader.set.lines.count) : 1)
                    .tint(Theme.accent)
                    .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: 760)
    }

    // MARK: Reading

    private var line: some View {
        VStack(spacing: 30) {
            Text(reader.line.text)
                .font(Theme.display(44, weight: .semibold))
                .foregroundStyle(reader.phase == .paused ? Theme.secondary : Theme.text)
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.6)
                .frame(maxWidth: 760)
                .id(reader.line.id)
                .transition(.opacity)
                .accessibilityIdentifier("lineToRead")
            LevelDots(level: reader.level, color: Theme.accentText).frame(height: 44)
            Text(hint).font(.title3).foregroundStyle(Theme.secondary).multilineTextAlignment(.center).frame(maxWidth: 620)
            if let last = reader.last { Text(marked(last.marks)).font(.callout).multilineTextAlignment(.center).frame(maxWidth: 700) }
        }
        .animation(.easeInOut(duration: 0.2), value: reader.line.id)
    }

    private var hint: String {
        switch reader.phase {
        case .starting: "One moment"
        case .paused: reader.note ?? "Paused"
        case .speaking: "Listening"
        default: reader.index == 0 ? "Read this out loud, the way you normally talk" : "Read this out loud"
        }
    }

    /// The line before, with the words that came out wrong underlined.
    private func marked(_ marks: [WordMatch.Mark]) -> AttributedString {
        var text = AttributedString(marks.allSatisfy(\.isRight) ? "Last line, all right: " : "Last line: ")
        text.foregroundColor = Theme.secondary
        for (index, mark) in marks.enumerated() {
            var word = AttributedString(mark.word)
            word.foregroundColor = mark.isRight ? Theme.secondary : .red
            if !mark.isRight { word.underlineStyle = Text.LineStyle.single }
            text += word
            if index + 1 < marks.count { text += AttributedString(" ") }
        }
        return text
    }

    // MARK: Afterwards

    private var working: some View {
        VStack(spacing: 18) {
            Text("Thank you").font(Theme.display(34, weight: .bold)).foregroundStyle(Theme.text)
            if let progress = voice.progress { WorkingRow(progress: progress).frame(maxWidth: 420) }
            if reader.set.id == ReadingSet.test.id {
                Text("Every engine listens to your lines now. The first time, Apple may have to download parts, so keep Wi-Fi on.")
                    .foregroundStyle(Theme.secondary).multilineTextAlignment(.center).frame(maxWidth: 520)
            }
        }
    }

    @ViewBuilder private var results: some View {
        let score = reader.set.id == ReadingSet.test.id ? voice.score(of: voice.engine) : voice.score(of: reader.set)
        VStack(spacing: 18) {
            Text(headline(score)).font(Theme.display(34, weight: .bold)).foregroundStyle(Theme.text).multilineTextAlignment(.center)
                .accessibilityIdentifier("readingResult")
            if let score {
                Text("\(score.right) of \(score.words) words right").font(.title3).foregroundStyle(Theme.secondary)
            }
            let new = voice.learned.filter { !reader.knownBefore.contains($0.id) }
            if new.isEmpty {
                Text(score?.mistakes == 0 ? "It understood every word." : "No new words to learn this time.").foregroundStyle(Theme.secondary)
            } else {
                Text(new.count == 1 ? "1 new word learned" : "\(new.count) new words learned").font(.headline).foregroundStyle(Theme.text)
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(new.prefix(6)) { one in
                        HStack(spacing: 10) {
                            Text(one.heard).foregroundStyle(Theme.secondary)
                            Image(systemName: "arrow.right").font(.footnote).foregroundStyle(Theme.secondary).accessibilityLabel("means")
                            Text(one.meant).fontWeight(.semibold).foregroundStyle(Theme.text)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                .padding(18)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
        }
        .frame(maxWidth: 620)
    }

    private func headline(_ score: EngineScore?) -> String {
        guard reader.set.id == ReadingSet.test.id else { return "Thank you" }
        guard score != nil else { return "The engines couldn't be compared. Check your internet and try again." }
        return "\(voice.engine.title) understands you best"
    }

    // MARK: Buttons

    @ViewBuilder private var controls: some View {
        switch reader.phase {
        case .starting, .listening, .speaking, .paused:
            HStack(spacing: 44) {
                control("arrow.counterclockwise", "Read again", action: reader.again).disabled(reader.index == 0).opacity(reader.index == 0 ? 0.4 : 1)
                if reader.phase == .paused {
                    control("mic.fill", "Go on", isMain: true, action: reader.resume)
                } else {
                    control("pause.fill", "Pause", isMain: true, action: reader.pause)
                }
                control("forward.end.fill", "Skip", action: reader.skip)
            }
        case .working:
            Color.clear.frame(height: 90)
        case .done, .failed:
            HStack(spacing: 16) {
                if let next = voice.sets.first(where: { voice.count(of: $0) < $0.lines.count && $0.id != reader.set.id }), reader.phase == .done {
                    wide("Next: \(next.title)", isMain: false) { close(next) }
                }
                wide("Done", isMain: true) { close(nil) }
            }
        }
    }

    private func control(_ symbol: String, _ label: String, isMain: Bool = false, action: @escaping @MainActor () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: isMain ? 28 : 20, weight: .semibold))
                    .foregroundStyle(isMain ? Theme.onAccent : Theme.text)
                    .frame(width: isMain ? 76 : 56, height: isMain ? 76 : 56)
                    .background(isMain ? Theme.accent : Theme.surface, in: Circle())
                Text(label).font(.footnote).foregroundStyle(Theme.secondary)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func wide(_ label: String, isMain: Bool, action: @escaping @MainActor () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.headline)
                .foregroundStyle(isMain ? Theme.onAccent : Theme.text)
                .padding(.horizontal, 26)
                .frame(minHeight: 52)
                .background(isMain ? Theme.accent : Theme.surface, in: Capsule())
        }
        .buttonStyle(.plain)
    }
}
