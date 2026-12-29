import AVFAudio
import DictationCore
import FoundationModels
import Speech
import SwiftUI
import UIKit

/// Shows whether each part Saywell relies on is working on this device.
struct ChecksView: View {
    private struct Check: Identifiable {
        let id: String
        let isFine: Bool
        let detail: String
    }

    @State private var checks: [Check] = []
    @State private var memory: [String] = []
    @State private var speeds: [(title: String, time: String?)] = []
    @State private var copied = false
    /// nil until the speech system has answered, which can take a while.
    @State private var hasEnglish: Bool?

    var body: some View {
        Form {
            Section {
                ForEach(checks) { check in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Image(systemName: check.isFine ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(check.isFine ? Theme.accentText : .red)
                        Text(check.id)
                        Spacer(minLength: 12)
                        Text(check.detail).foregroundStyle(Theme.secondary).multilineTextAlignment(.trailing)
                    }
                    .accessibilityElement(children: .combine)
                }
            } header: {
                Text("Checks")
            } footer: {
                Text("On the keyboard itself, hold the mic for a second to see the same in one line. That works inside a game too.")
            }
            Section {
                ForEach(speeds, id: \.title) { speed in LabeledContent(speed.title, value: speed.time ?? "Not yet") }
            } header: {
                Text("Speed")
            } footer: {
                Text("On this device, the average of the last ten times. \"Text ready\" counts from the checkmark.")
            }
            Section {
                if memory.isEmpty {
                    Text("Nothing yet. Dictate with the keyboard, then come back.").foregroundStyle(Theme.secondary)
                }
                ForEach(Array(memory.enumerated()), id: \.offset) { _, line in Text(line).font(.caption.monospaced()) }
            } header: {
                Text("Keyboard memory, newest last")
            } footer: {
                Text("iOS closes a keyboard that uses too much memory.")
            }
            Section {
                Button(copied ? "Copied" : "Copy this report") {
                    UIPasteboard.general.string = report
                    copied = true
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .safeAreaPadding(.bottom, 80)
        .task {
            while !Task.isCancelled, hasEnglish != true {
                hasEnglish = await SpeechTranscriber.installedLocales.contains { $0.language.languageCode == .english }
                try? await Task.sleep(for: .seconds(5))
            }
        }
        .task {
            while !Task.isCancelled {
                await refresh()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    private var report: String {
        (checks.map { "\($0.isFine ? "OK " : "NO ")\($0.id): \($0.detail)" } + speeds.map { "\($0.title): \($0.time ?? "not yet")" } + memory)
            .joined(separator: "\n")
    }

    private func refresh() async {
        // Other processes answer these, which can take seconds on a busy iPad.
        let (microphone, hasSpeech, apple, hasKey) = await Task.detached {
            (
                AVAudioApplication.shared.recordPermission == .granted, SpeechTranscriber.isAvailable, Self.appleIntelligence,
                Brain.geminiClient() != nil
            )
        }.value
        let link = DictateLink.link
        let usesGemini = Brain.choice == .gemini
        checks = [
            Check(id: "This device", isFine: true, detail: "\(Self.machine), \(UIDevice.current.systemName) \(UIDevice.current.systemVersion)"),
            Check(id: "Microphone", isFine: microphone, detail: microphone ? "Allowed" : "Not allowed"),
            Check(
                id: "Speech to text", isFine: hasSpeech,
                detail: !hasSpeech
                    ? "Not on this device" : (hasEnglish == false ? "Ready, English downloads on first use" : "Ready")),
            Check(id: "Speech engine", isFine: true, detail: SpeechEngine.current.title),
            Check(
                id: "In the keyboard", isFine: !SpeechEngine.current.readsAfterwards || secondReading.map { $0.hasPrefix("Works") } ?? true,
                detail: SpeechEngine.current.readsAfterwards ? secondReading ?? "Not used yet" : "The same engine"),
            Check(id: "Words learned", isFine: true, detail: "\(DictateLink.place.readVoice().learned.count), from \(DictateLink.place.readMessages().count) messages"),
            Check(id: "Apple's AI", isFine: apple.isFine, detail: apple.detail),
            Check(
                id: "Gemini", isFine: !usesGemini || hasKey,
                detail: usesGemini ? (hasKey ? "On" : "No key saved") : "Off"),
            Check(
                id: "Shared folder", isFine: link != nil,
                detail: link == nil ? "Missing: settings can't reach the keyboard" : "Works"),
            Check(
                id: "Keyboard", isFine: KeyboardStatus.isListed || link?.keyboardPresent(now: .now) == true,
                detail: link?.keyboardPresent(now: .now) == true
                    ? "On screen now" : (KeyboardStatus.isListed ? "Turned on" : "Not turned on, or not seen yet")),
        ]
        memory = Self.memoryLog()
        speeds = Speed.allCases.map { ($0.title, $0.shown) }
    }

    /// What the keyboard says about the open engine.
    private var secondReading: String? { DictateLink.defaults.string(forKey: "secondReading") }

    nonisolated private static var appleIntelligence: (isFine: Bool, detail: String) {
        switch AppleCleaner.model.availability {
        case .available: (true, "Ready")
        case .unavailable(.appleIntelligenceNotEnabled): (false, "Turn on Apple Intelligence in Settings")
        case .unavailable(.deviceNotEligible): (false, "This device can't run it")
        case .unavailable(.modelNotReady): (false, "Still downloading")
        case .unavailable: (false, "Not available")
        }
    }

    /// The model as Apple names it inside the system, such as "iPad14,3".
    private static var machine: String {
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: &info.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }

    private static func memoryLog() -> [String] {
        guard let folder = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: DictateLink.group),
            let text = try? String(contentsOf: folder.appendingPathComponent("Library/Caches/memory.log"), encoding: .utf8)
        else { return [] }
        return text.split(separator: "\n").suffix(12).map(String.init)
    }
}
