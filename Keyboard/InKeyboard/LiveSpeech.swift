import AVFAudio
import DictationCore
import Foundation
import Speech

/// Apple's on-device speech model, fed the keyboard's audio chunks as they arrive.
@MainActor
final class LiveSpeech {
    private let inputFormat: AVAudioFormat?
    private let onText: (String) -> Void
    private var analyzer: SpeechAnalyzer?
    private var analyzerFormat: AVAudioFormat?
    private var converter: AVAudioConverter?
    private var continuation: AsyncStream<AnalyzerInput>.Continuation?
    private var results: Task<Void, Never>?
    private var setup: Task<Void, Never>?
    /// Audio that arrived before the analyzer was ready.
    private var pending: [Data] = []
    private var transcript = LiveTranscript()
    private var fed = 0
    /// The open engine, when that is the one in use. It reads the whole recording at the end.
    private let second: SecondReading?

    /// What has been heard so far.
    var text: String { transcript.text }

    init(sampleRate: Double, onText: @escaping (String) -> Void) {
        self.onText = onText
        inputFormat = AVAudioFormat(
            commonFormat: .pcmFormatInt16, sampleRate: sampleRate, channels: 1, interleaved: true)
        second = SecondReading(sampleRate: sampleRate)
        setup = Task { [weak self] in await self?.prepare() }
    }

    private func prepare() async {
        do {
            // The app installed the model of the engine that was picked. Without it, the engine
            // Saywell starts out with does the work: a download could take minutes.
            let picked = SpeechEngine.current
            let isReady = picked == .standard || picked == .cohere ? true : await picked.isReady()
            let engine = isReady && picked != .cohere ? picked : .standard
            let listener = try await engine.ready(isLive: true)
            guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [listener.module]),
                let inputFormat
            else { return }
            let analyzer = SpeechAnalyzer(modules: [listener.module])
            let (inputs, continuation) = AsyncStream<AnalyzerInput>.makeStream()
            try await analyzer.start(inputSequence: inputs)
            self.analyzer = analyzer
            self.analyzerFormat = format
            self.continuation = continuation
            if format != inputFormat {
                converter = AVAudioConverter(from: inputFormat, to: format)
                converter?.primeMethod = .none
            }
            results = Task { [weak self] in
                do {
                    try await listener.listen { [weak self] text, isFinal in await self?.heard(text, isFinal: isFinal) }
                } catch {
                    // Cut short by cancel(): what was heard so far stands.
                }
            }
            let held = pending
            pending = []
            held.forEach(feed)
        } catch {
            // No speech model: finish() returns nothing and the keyboard says so.
        }
    }

    private func heard(_ text: String, isFinal: Bool) { onText(transcript.apply(text, isFinal: isFinal)) }

    func append(_ pcm: Data) {
        second?.append(pcm)
        guard analyzerFormat != nil else {
            pending.append(pcm)
            return
        }
        feed(pcm)
    }

    private func feed(_ pcm: Data) {
        let frames = pcm.count / 2
        guard frames > 0, let inputFormat, let analyzerFormat,
            let source = AVAudioPCMBuffer(pcmFormat: inputFormat, frameCapacity: AVAudioFrameCount(frames))
        else { return }
        source.frameLength = AVAudioFrameCount(frames)
        pcm.withUnsafeBytes { raw in
            guard let base = raw.baseAddress, let target = source.int16ChannelData?[0] else { return }
            memcpy(target, base, frames * 2)
        }
        var buffer = source
        if let converter {
            let ratio = analyzerFormat.sampleRate / inputFormat.sampleRate
            let capacity = AVAudioFrameCount((Double(frames) * ratio).rounded(.up)) + 32
            guard let output = AVAudioPCMBuffer(pcmFormat: analyzerFormat, frameCapacity: capacity) else { return }
            let once = OnceFlag()
            var error: NSError?
            converter.convert(to: output, error: &error) { _, status in
                if once.isSet {
                    status.pointee = .noDataNow
                    return nil
                }
                once.isSet = true
                status.pointee = .haveData
                return source
            }
            guard error == nil, output.frameLength > 0 else { return }
            buffer = output
        }
        fed += 1
        continuation?.yield(AnalyzerInput(buffer: buffer))
    }

    /// Ends the input, waits for the last words and returns the whole transcript.
    func finish() async -> String {
        guard let second else { return await finishLive() }
        // Both work at the same time, and the careful one is usually done first.
        let live = Task { await finishLive() }
        let careful = await second.text()
        if let careful, SecondEar.pick(careful, over: transcript.text) == careful { return careful }
        return SecondEar.pick(careful, over: await live.value)
    }

    private func finishLive() async -> String {
        await setup?.value
        continuation?.finish()
        guard let analyzer, fed > 0 else {
            stopListening()
            return transcript.text
        }
        // Finishing normally takes well under a second. If it stalls, cut it short.
        let watchdog = Task {
            try await Task.sleep(for: .seconds(6))
            await analyzer.cancelAndFinishNow()
        }
        do {
            try await analyzer.finalizeAndFinishThroughEndOfInput()
        } catch {
            await analyzer.cancelAndFinishNow()
        }
        watchdog.cancel()
        let results = results
        let cutoff = Task {
            try await Task.sleep(for: .seconds(8))
            results?.cancel()
        }
        await results?.value
        cutoff.cancel()
        return transcript.text
    }

    func cancel() {
        stopListening()
        second?.cancel()
    }

    private func stopListening() {
        setup?.cancel()
        continuation?.finish()
        results?.cancel()
        if let analyzer { Task { await analyzer.cancelAndFinishNow() } }
    }
}

private final class OnceFlag: @unchecked Sendable {
    var isSet = false
}
