import AVFAudio
import DictationCore
import Foundation

/// Reads a dictation again once it is over: with the online engine if the user turned that on, or with
/// the open one if the voice test picked it and iOS gives this keyboard the memory for it. Whatever goes wrong here, the words Apple heard
/// are typed instead.
@MainActor
final class SecondReading {
    private static let rate = 16_000.0
    /// Two minutes. Anything longer takes too much memory and time here, so Apple's words are used.
    private static let longest = 120 * 16_000

    /// The dictation being recorded or read right now.
    private static weak var current: SecondReading?

    private let converter: AVAudioConverter
    private let from: AVAudioFormat
    private let to: AVAudioFormat
    private var sound: [Int16] = []
    private var isTooLong = false
    private let isOnline: Bool

    /// Nil when Apple's engine should do the work alone.
    init?(sampleRate: Double) {
        let isOnline = SpeechEngine.current == .online
        guard isOnline || (Self.isWanted && Self.hasRoom),
            let from = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: sampleRate, channels: 1, interleaved: true),
            let to = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Self.rate, channels: 1, interleaved: true),
            let converter = AVAudioConverter(from: from, to: to)
        else { return nil }
        self.from = from
        self.to = to
        self.converter = converter
        self.isOnline = isOnline
        converter.primeMethod = .none
        if isOnline {
            Task { await OnlineSpeech.connect() }
            return
        }
        Self.current = self
        // It loads while the user speaks.
        Self.load()
    }

    func append(_ pcm: Data) {
        let frames = AVAudioFrameCount(pcm.count / 2)
        guard frames > 0, !isTooLong else { return }
        guard sound.count < Self.longest else {
            isTooLong = true
            sound = []
            return
        }
        guard let input = AVAudioPCMBuffer(pcmFormat: from, frameCapacity: frames),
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
    func text(within limit: Double? = nil) async -> String? {
        // It only has the start, and that must not replace the whole.
        guard !isTooLong else {
            cancel()
            return nil
        }
        if isOnline { return await textFromOnline() }
        let samples = sound.map { Float($0) / 32_768 }
        sound = []
        let started = Date.now
        let limit = limit ?? SecondEar.patience(for: Double(samples.count) / Self.rate)
        Self.reads += 1
        let text = try? await withTimeLimit(.seconds(limit)) {
            // Lowered when the work really ends, which can be after the time is up.
            defer {
                Task { @MainActor in
                    Self.reads -= 1
                    await Self.rest()
                }
            }
            return try await OpenSpeech.transcribe(samples)
        }
        if text != nil {
            let took = Date.now.timeIntervalSince(started)
            Self.kills = 0
            Self.report(String(format: "Works, %.1f seconds", took))
            MemoryLog.note(String(format: "second-reading took=%.1fs", took))
        }
        if Self.current === self { Self.current = nil }
        // If it wasn't ready in time, as happens the first time, it still gets ready for the next one.
        await Self.rest()
        return text
    }

    private func textFromOnline() async -> String? {
        let samples = sound
        sound = []
        let started = Date.now
        do {
            let limit = SecondEar.onlinePatience(for: Double(samples.count) / Self.rate)
            let text = try await withTimeLimit(.seconds(limit)) { try await OnlineSpeech.transcribe(samples) }
            Self.report(String(format: "Works, %.1f seconds", Date.now.timeIntervalSince(started)))
            return text
        } catch {
            Self.report("This iPad did it last time. \(Brain.message(for: error))")
            return nil
        }
    }

    /// The dictation was called off, or its words came from somewhere else.
    func cancel() {
        sound = []
        if Self.current === self { Self.current = nil }
        Task { await Self.rest() }
    }

    #if DEBUG
        /// Reads a sound file through the same steps as a recording, for a test without a microphone.
        static func read(fileAt url: URL) async -> String? {
            guard let file = try? AVAudioFile(forReading: url, commonFormat: .pcmFormatInt16, interleaved: true),
                let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
                (try? file.read(into: buffer)) != nil, let samples = buffer.int16ChannelData?[0],
                let reading = SecondReading(sampleRate: file.processingFormat.sampleRate)
            else { return nil }
            for start in stride(from: 0, to: Int(buffer.frameLength), by: 4096) {
                reading.append(Data(bytes: samples + start, count: min(4096, Int(buffer.frameLength) - start) * 2))
            }
            // A simulator does this without the chip made for it, many times slower.
            return await reading.text(within: 60)
        }
    #endif

    // MARK: Memory

    private static var isWanted: Bool { SpeechEngine.current == .cohere && OpenSpeech.isInstalled }

    /// iOS closes a keyboard that takes too much memory, without a word. After that happened twice
    /// the open engine stays out of this keyboard.
    private static var hasRoom: Bool {
        if isBusy, !isBusyHere {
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
        set {
            isBusyHere = newValue
            UserDefaults.standard.set(newValue, forKey: "secondReadingBusy")
        }
    }

    /// The same, but only for this start of the keyboard: a second dictation while the engine is
    /// still loading for the first is nothing to worry about.
    private static var isBusyHere = false

    private static var kills: Int {
        get { UserDefaults.standard.integer(forKey: killsKey) }
        set { UserDefaults.standard.set(newValue, forKey: killsKey) }
    }
    /// A new version of Saywell gets a new try.
    private static let killsKey = "secondReadingKills-" + (Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "")

    /// Shown on the app's Checks page.
    private static func report(_ words: String) { DictateLink.defaults.set(words, forKey: "secondReading") }

    /// How many times it is being loaded right now, and how many recordings it is reading.
    private static var loads = 0
    private static var reads = 0

    private static func load() {
        isBusy = true
        loads += 1
        Task(priority: .userInitiated) {
            let started = Date.now
            try? await OpenSpeech.getReady()
            loads -= 1
            MemoryLog.note(String(format: "second-engine-loaded took=%.1fs", Date.now.timeIntervalSince(started)))
            // The dictation may have been called off meanwhile.
            await rest()
        }
    }

    /// Lets the engine go, unless a dictation needs it or it is still being loaded.
    private static func rest() async {
        guard current == nil, loads == 0, reads == 0 else { return }
        await OpenSpeech.letGo()
        if current == nil, loads == 0, reads == 0, isBusy { isBusy = false }
    }

    /// The first time, iOS takes many seconds to prepare the engine for this keyboard. That is done
    /// when the keyboard opens, not while somebody waits for their words.
    static func warmUp() {
        let version = ProcessInfo.processInfo.operatingSystemVersionString
        guard isWanted, UserDefaults.standard.string(forKey: "secondReadingWarm") != version, hasRoom else { return }
        isBusy = true
        loads += 1
        Task {
            if (try? await OpenSpeech.getReady()) != nil {
                UserDefaults.standard.set(version, forKey: "secondReadingWarm")
                MemoryLog.note("second-engine-warm")
            }
            loads -= 1
            await rest()
        }
    }

    /// The keyboard goes away: iOS may close it from here on, and that means nothing.
    static func keyboardCloses() {
        if isBusy { isBusy = false }
        Task { await rest() }
    }
}
