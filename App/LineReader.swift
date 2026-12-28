import DictationCore
import Foundation
import Observation

/// Takes somebody through a set of lines: each one is shown, recorded and kept, and the next one
/// comes up by itself after a pause.
@MainActor @Observable
final class LineReader: Identifiable {
    enum Phase: Equatable {
        case starting, listening, speaking, paused
        /// All lines are read and the engines are at work.
        case working
        case done
        case failed(String)
    }

    let set: ReadingSet
    private(set) var phase = Phase.starting
    private(set) var index: Int
    private(set) var level: Float = 0
    /// Why it paused by itself.
    private(set) var note: String?
    /// How the line before came out.
    private(set) var last: (line: ReadingLine, marks: [WordMatch.Mark])?
    /// What had been learned before these lines, to show what is new.
    let knownBefore: Set<String>

    @ObservationIgnored private let voice: VoiceModel
    /// It may hold the microphone open for the keyboard, which has to wait while somebody reads.
    @ObservationIgnored private let bridge: KeyboardBridge
    @ObservationIgnored private var wasListening = false
    @ObservationIgnored private let recorder = LineRecorder()
    @ObservationIgnored private let isScripted: Bool
    @ObservationIgnored private var script: Task<Void, Never>?
    /// Pauses when nobody reads, so that the microphone isn't open for nothing.
    @ObservationIgnored private var patience: Task<Void, Never>?

    init(set: ReadingSet, voice: VoiceModel, bridge: KeyboardBridge, isScripted: Bool) {
        self.set = set
        self.voice = voice
        self.bridge = bridge
        self.isScripted = isScripted
        knownBefore = Set(voice.learned.map(\.id))
        // Goes on where it was left. A set that was read to the end starts over.
        index = set.lines.firstIndex { !voice.isRead($0) } ?? 0
        recorder.onLevel = { [weak self] level, isSpeaking in Task { @MainActor in self?.show(level, isSpeaking) } }
        recorder.onLine = { [weak self] samples in Task { @MainActor in self?.finishLine(samples) } }
        recorder.onTooLong = { [weak self] in
            Task { @MainActor in
                self?.pause()
                self?.note = "There is too much noise to hear where you stop. Read this one again when it's quieter."
            }
        }
        recorder.onLost = { [weak self] in Task { @MainActor in self?.pause() } }
    }

    var line: ReadingLine { self.set.lines[min(index, self.set.lines.count - 1)] }

    var isReading: Bool {
        switch phase {
        case .starting, .listening, .speaking, .paused: true
        case .working, .done, .failed: false
        }
    }

    func start() async {
        guard !isScripted else {
            listen()
            return
        }
        guard await AppleTranscriber.requestMicrophone() else {
            phase = .failed("Saywell may not use the microphone. Turn it on in Settings, Apps, Saywell.")
            return
        }
        if bridge.isListening {
            wasListening = true
            await bridge.stopListening()
        }
        // The page may have been put away meanwhile.
        guard isReading else { return }
        do {
            try recorder.open()
            listen()
        } catch {
            phase = .failed("Couldn't open the microphone. Close other apps that use it and try again.")
        }
    }

    private func listen() {
        phase = .listening
        note = nil
        guard isScripted else {
            recorder.listen()
            waitForWords()
            return
        }
        script?.cancel()
        script = Task {
            for step in 0..<3 {
                // The second line stays long enough to be looked at.
                try? await Task.sleep(for: .milliseconds(index == 1 ? 900 : 40))
                guard !Task.isCancelled else { return }
                show([0.4, 0.8, 0.5][step], true)
            }
            finishLine([])
        }
    }

    private func waitForWords() {
        patience?.cancel()
        patience = Task { [weak self] in
            try? await Task.sleep(for: .seconds(45))
            guard !Task.isCancelled, self?.phase == .listening else { return }
            self?.pause()
        }
    }

    private func show(_ level: Float, _ isSpeaking: Bool) {
        guard phase == .listening || phase == .speaking else { return }
        self.level = level
        guard isSpeaking != (phase == .speaking) else { return }
        phase = isSpeaking ? .speaking : .listening
        // It was only a cough, so the wait starts again.
        if !isSpeaking { waitForWords() }
    }

    private func finishLine(_ samples: [Int16]) {
        guard phase == .listening || phase == .speaking else { return }
        let read = line
        voice.keep(samples, for: read)
        level = 0
        Task {
            guard let heard = await voice.hear(read) else { return }
            last = (read, WordMatch(meant: read.text, heard: heard.text).marks)
        }
        next()
    }

    private func next() {
        if index + 1 < set.lines.count {
            index += 1
            listen()
        } else {
            finish()
        }
    }

    private func finish() {
        phase = .working
        letGo()
        Task {
            if set.id == ReadingSet.test.id { await voice.compare() } else { await voice.learn() }
            phase = .done
        }
    }

    func pause() {
        guard phase == .listening || phase == .speaking else { return }
        script?.cancel()
        patience?.cancel()
        recorder.close()
        level = 0
        phase = .paused
    }

    /// Gives the microphone back.
    private func letGo() {
        script?.cancel()
        patience?.cancel()
        recorder.close()
        guard wasListening else { return }
        wasListening = false
        Task { await bridge.startListening() }
    }

    func resume() {
        guard phase == .paused else { return }
        Task { await start() }
    }

    /// Back to the line before, to read it again.
    func again() {
        guard index > 0 else { return }
        index -= 1
        last = nil
        if phase != .paused { listen() }
    }

    func skip() {
        guard phase != .working, phase != .done else { return }
        if phase == .paused { index = min(index + 1, set.lines.count - 1) } else { next() }
    }

    /// Ends early. What was read so far still counts.
    func close() {
        letGo()
        guard phase != .working, phase != .done else { return }
        phase = .done
        if set.id != ReadingSet.test.id { Task { await voice.learn() } }
    }
}
