import AVFAudio
import DictationCore

/// Records lines read out loud, one after the other, without a tap in between: a pause ends a
/// line. Nothing but the lines themselves is handed on.
final class LineRecorder: @unchecked Sendable {
    static let sampleRate = 16_000

    /// How loud it is, 0 to 1, and whether somebody is reading. About ten times a second.
    var onLevel: (@Sendable (Float, Bool) -> Void)?
    /// A line is finished.
    var onLine: (@Sendable ([Int16]) -> Void)?
    /// The sound doesn't stop, so nobody can tell where the line ends.
    var onTooLong: (@Sendable () -> Void)?
    /// A call came in, or headphones came or went.
    var onLost: (@Sendable () -> Void)?

    private let engine = AVAudioEngine()
    private let lock = NSLock()
    private var gate = SpeechGate()
    private var samples: [Int16] = []
    private var isListening = false
    private var converter: AVAudioConverter?
    private var observers: [NSObjectProtocol] = []
    private var isOpen = false
    /// Sound kept from just before somebody starts to read, so that no first letter is lost.
    private static let lead = sampleRate / 2

    func open() throws {
        guard !isOpen else { return }
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord, mode: .default, options: [.duckOthers, .allowBluetoothHFP])
            try session.setActive(true)
        } catch {
            throw TranscriberError.microphoneUnavailable
        }
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0,
            let plain = AVAudioFormat(
                commonFormat: .pcmFormatInt16, sampleRate: Double(Self.sampleRate), channels: 1, interleaved: true),
            let converter = AVAudioConverter(from: format, to: plain)
        else {
            Self.letOthersPlay()
            throw TranscriberError.microphoneUnavailable
        }
        converter.primeMethod = .none
        self.converter = converter
        input.installTap(onBus: 0, bufferSize: 2048, format: format) { [weak self] buffer, _ in self?.accept(buffer) }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            Self.letOthersPlay()
            throw TranscriberError.microphoneUnavailable
        }
        isOpen = true
        let center = NotificationCenter.default
        let lost: @Sendable (Notification) -> Void = { [weak self] _ in self?.onLost?() }
        observers = [
            center.addObserver(forName: AVAudioSession.interruptionNotification, object: session, queue: nil, using: lost),
            center.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil, using: lost),
        ]
    }

    /// Waits for the next line.
    func listen() {
        lock.withLock {
            gate.reset()
            samples = []
            isListening = true
        }
    }

    /// Stops listening without closing the microphone. What was heard of a line is dropped.
    func hold() {
        lock.withLock {
            isListening = false
            samples = []
        }
    }

    func close() {
        hold()
        guard isOpen else { return }
        isOpen = false
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers = []
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        Self.letOthersPlay()
    }

    private static func letOthersPlay() {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// Called on the audio thread.
    private func accept(_ buffer: AVAudioPCMBuffer) {
        guard let heard = converted(buffer), !heard.isEmpty else { return }
        let sum = heard.reduce(0.0) { $0 + pow(Double($1) / 32768, 2) }
        let decibels = 10 * log10(max(sum / Double(heard.count), 1e-10))
        let (isSpeaking, line, isTooLong) = lock.withLock { () -> (Bool, [Int16]?, Bool) in
            guard isListening else { return (false, nil, false) }
            samples += heard
            switch gate.hear(decibels: decibels, seconds: Double(heard.count) / Double(Self.sampleRate)) {
            case .waiting:
                if samples.count > Self.lead { samples.removeFirst(samples.count - Self.lead) }
                return (false, nil, false)
            case .speaking:
                return (true, nil, false)
            case .finished:
                isListening = false
                defer { samples = [] }
                return (false, samples, false)
            case .tooLong:
                isListening = false
                samples = []
                return (false, nil, true)
            }
        }
        onLevel?(Float(min(max((decibels + 55) / 35, 0), 1)), isSpeaking)
        if let line { onLine?(line) }
        if isTooLong { onTooLong?() }
    }

    private func converted(_ buffer: AVAudioPCMBuffer) -> [Int16]? {
        guard let converter else { return nil }
        let ratio = converter.outputFormat.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 32
        guard let output = AVAudioPCMBuffer(pcmFormat: converter.outputFormat, frameCapacity: capacity) else { return nil }
        let once = Once()
        var error: NSError?
        converter.convert(to: output, error: &error) { _, status in
            if once.isDone {
                status.pointee = .noDataNow
                return nil
            }
            once.isDone = true
            status.pointee = .haveData
            return buffer
        }
        guard error == nil, let data = output.int16ChannelData else { return nil }
        return Array(UnsafeBufferPointer(start: data[0], count: Int(output.frameLength)))
    }

    private final class Once: @unchecked Sendable { var isDone = false }
}
