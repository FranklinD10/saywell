import AVFAudio
import DictationCore
import Foundation

/// Reads a dictation again with the open engine once it is over, if the voice test picked that one
/// and iOS gives this keyboard the memory for it. Whatever goes wrong here, the words Apple heard
/// are typed instead.
@MainActor
final class SecondReading {
    private static let rate = 16_000.0
    /// Two minutes: longer than the keyboard records.
    private static let longest = 120 * 16_000

    private let converter: AVAudioConverter
    private let from: AVAudioFormat
    private let to: AVAudioFormat
    private var sound: [Int16] = []

    /// Nil when Apple's engine should do the work alone.
    init?(sampleRate: Double) {
        guard Self.isWanted, Self.hasRoom,
            let from = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: sampleRate, channels: 1, interleaved: true),
            let to = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Self.rate, channels: 1, interleaved: true),
            let converter = AVAudioConverter(from: from, to: to)
        else { return nil }
        self.from = from
        self.to = to
        self.converter = converter
        converter.primeMethod = .none
        // It loads while the user speaks.
        Self.load()
    }

    func append(_ pcm: Data) {
        let frames = AVAudioFrameCount(pcm.count / 2)
        guard frames > 0, sound.count < Self.longest, let input = AVAudioPCMBuffer(pcmFormat: from, frameCapacity: frames),
            let output = AVAudioPCMBuffer(pcmFormat: to, frameCapacity: AVAudioFrameCount(Double(frames) * Self.rate / from.sampleRate) + 32)
        else { return }
        input.frameLength = frames
        pcm.withUnsafeBytes { raw in
            if let base = raw.baseAddress, let target = input.int16ChannelData?[0] { memcpy(target, base, Int(frames) * 2) }
        }
        nonisolated(unsafe) var next: AVAudioPCMBuffer? = input
        var error: NSError?
        converter.convert(to: output, error: &error) { _, status in
            defer { next = nil }
            status.pointee = next == nil ? .noDataNow : .haveData
            return next
        }
        guard error == nil, let samples = output.int16ChannelData?[0] else { return }
        sound.append(contentsOf: UnsafeBufferPointer(start: samples, count: Int(output.frameLength)))
    }

    /// What was said, or nil when the engine can't tell in time.
    func text() async -> String? {
        let samples = sound.map { Float($0) / 32_768 }
        sound = []
        let started = Date.now
        let limit = SecondEar.patience(for: Double(samples.count) / Self.rate)
        let text = try? await withTimeLimit(.seconds(limit)) { try await OpenSpeech.transcribe(samples) }
        if text != nil {
            let took = Date.now.timeIntervalSince(started)
            Self.isBusy = false
            Self.kills = 0
            Self.report(String(format: "Works, %.1f seconds", took))
            MemoryLog.note(String(format: "second-reading took=%.1fs", took))
        }
        await Self.rest()
        return text
    }

    // MARK: Memory

    private static var isWanted: Bool { SpeechEngine.current == .cohere && OpenSpeech.isInstalled }

    /// iOS closes a keyboard that takes too much memory, without a word. After that happened twice
    /// the open engine stays out of this keyboard.
    private static var hasRoom: Bool {
        if isBusy {
            isBusy = false
            kills += 1
        }
        let room = MemoryLog.room
        guard kills < 2, SecondEar.fitsKeyboard(used: room.used, left: room.left) else {
            report(String(format: "Too little memory here (%.0f MB), so Apple's does the work", room.used + room.left))
            return false
        }
        return true
    }

    /// True while the engine is at work. Still true at the next start, it means iOS closed the keyboard.
    private static var isBusy: Bool {
        get { UserDefaults.standard.bool(forKey: "secondReadingBusy") }
        set { UserDefaults.standard.set(newValue, forKey: "secondReadingBusy") }
    }

    private static var kills: Int {
        get { UserDefaults.standard.integer(forKey: "secondReadingKills") }
        set { UserDefaults.standard.set(newValue, forKey: "secondReadingKills") }
    }

    /// Shown on the app's Checks page.
    private static func report(_ words: String) { DictateLink.defaults.set(words, forKey: "secondReading") }

    private static func load() {
        isBusy = true
        Task.detached(priority: .userInitiated) {
            let started = Date.now
            try? await OpenSpeech.getReady()
            let took = Date.now.timeIntervalSince(started)
            await MainActor.run { MemoryLog.note(String(format: "second-engine-loaded took=%.1fs", took)) }
        }
    }

    private static func rest() async {
        await OpenSpeech.letGo()
        isBusy = false
    }

    /// The first time, iOS takes many seconds to prepare the engine for this keyboard. That is done
    /// when the keyboard opens, not while somebody waits for their words.
    static func warmUp() {
        let version = ProcessInfo.processInfo.operatingSystemVersionString
        guard isWanted, UserDefaults.standard.string(forKey: "secondReadingWarm") != version, hasRoom else { return }
        isBusy = true
        Task {
            guard (try? await OpenSpeech.getReady()) != nil else { return isBusy = false }
            UserDefaults.standard.set(version, forKey: "secondReadingWarm")
            MemoryLog.note("second-engine-warm")
            await rest()
        }
    }

    /// The keyboard goes away: iOS may close it from here on, and that means nothing.
    static func keyboardCloses() { if isBusy { isBusy = false } }
}
