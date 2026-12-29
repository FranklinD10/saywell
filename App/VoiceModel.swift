import CryptoKit
import DictationCore
import Foundation
import Observation
import Synchronization
import TypingModel

/// What the app knows about its user's voice: the lines they read out, how each speech engine
/// understood them, and the words that keep coming out wrong. All of it stays on the device.
@MainActor @Observable
final class VoiceModel {
    struct Heard: Codable, Equatable, Sendable {
        var text: String
        var seconds: Double
    }

    struct Progress: Equatable {
        var done: Int
        var total: Int
        var what: String
    }

    /// Turns the recording of a line into text.
    typealias Ears = @Sendable (_ file: URL, _ engine: SpeechEngine, _ line: ReadingLine) async throws -> String

    private struct Saved: Codable {
        /// When each line was read, by its id.
        var read: [String: Date] = [:]
        /// What was made of each line: by its id, then by the engine's.
        var heard: [String: [String: Heard]] = [:]
        /// How the engines did in the last voice test.
        var scores: [EngineScore] = []
        /// The engine in use before that test, to say what changed.
        var before: String?
    }

    private(set) var engine = SpeechEngine.current
    /// The words that come out wrong, from the lines and from corrections in the keyboard.
    private(set) var learned: [Mishearing] = []
    private(set) var progress: Progress?
    private var saved = Saved()
    /// What the lines taught. Corrections are in the keyboard's own file.
    private var memory = VoiceMemory()

    @ObservationIgnored private let folder: URL
    @ObservationIgnored private let dictionary: DictionaryModel
    @ObservationIgnored private let ears: Ears
    @ObservationIgnored private let engines: @Sendable () async -> [SpeechEngine]
    @ObservationIgnored private let corrector = Corrector()

    init(folder: URL, dictionary: DictionaryModel, ears: @escaping Ears = VoiceModel.realEars,
        engines: @escaping @Sendable () async -> [SpeechEngine] = { await SpeechEngine.available() })
    {
        self.folder = folder
        self.dictionary = dictionary
        self.ears = ears
        self.engines = engines
        if let data = try? Data(contentsOf: savedURL), let known = try? JSONDecoder().decode(Saved.self, from: data) { saved = known }
        memory = DictateLink.place.readVoice(.app)
        refresh()
    }

    private var savedURL: URL { folder.appendingPathComponent("training.json") }

    /// Reads again what the keyboard learned meanwhile.
    func refresh() {
        let all = memory.merged(with: DictateLink.place.readVoice(.keyboard))
        learned = all.learned
        corrector.use(all)
    }

    /// Takes over what a backup knows about this voice, and its speech engine when this iPad has it.
    func putBack(_ backup: Backup) async -> Int {
        let count = memory.takeOver(backup.voice, known: memory.merged(with: DictateLink.place.readVoice(.keyboard)))
        try? DictateLink.place.writeVoice(memory, .app)
        refresh()
        if let saved = backup.engine.flatMap(SpeechEngine.init), saved != engine, await engines().contains(saved) {
            engine = saved
            SpeechEngine.current = saved
        }
        return count
    }

    /// Puts right the words this user is known to be misheard on. Safe to call from any thread.
    nonisolated func correct(_ text: String) -> String { corrector.correct(text) }

    /// The keyboard corrects the dictations it asked for by itself.
    func setServingKeyboard(_ isServing: Bool) { corrector.setServingKeyboard(isServing) }

    // MARK: Lines

    var sets: [ReadingSet] {
        ([ownMessages] + ReadingSet.practice.map(Optional.some) + [ReadingSet.own(dictionary.entries.map(\.term).filter { !$0.isEmpty })]).compactMap { $0 }
    }

    @ObservationIgnored private lazy var ownMessages = ReadingSet.messages(
        DictateLink.place.readMessages().often.map(\.sent) + MacroShelf.read().macros.filter(\.commands.isEmpty).map(\.text))

    func count(of set: ReadingSet) -> Int { set.lines.filter { saved.read[$0.id] != nil }.count }
    func isRead(_ line: ReadingLine) -> Bool { saved.read[line.id] != nil }
    var recordingCount: Int { saved.read.count }

    private func file(for line: ReadingLine) -> URL {
        let name = SHA256.hash(data: Data(line.id.utf8)).prefix(10).map { String(format: "%02x", $0) }.joined()
        return folder.appendingPathComponent(name + ".wav")
    }

    /// Keeps a line that was just read, in place of an older reading of it.
    func keep(_ samples: [Int16], for line: ReadingLine) {
        let file = file(for: line)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            var place = folder
            try? place.setResourceValues(values)
            try WaveFile.data(samples: samples, sampleRate: LineRecorder.sampleRate).write(to: file, options: .atomic)
        } catch {
            return
        }
        saved.read[line.id] = .now
        saved.heard[line.id] = nil
        save()
    }

    private func save() { try? JSONEncoder().encode(saved).write(to: savedURL, options: .atomic) }

    /// What the engine in use makes of a line that was read.
    func hear(_ line: ReadingLine) async -> Heard? { await hear(line, with: engine) }

    private func hear(_ line: ReadingLine, with engine: SpeechEngine) async -> Heard? {
        if let known = saved.heard[line.id]?[engine.id] { return known }
        guard let read = saved.read[line.id] else { return nil }
        let (ears, file) = (ears, file(for: line))
        let started = Date.now
        guard let text = try? await withTimeLimit(.seconds(25), { try await ears(file, engine, line) }) else { return nil }
        let heard = Heard(text: text, seconds: Date.now.timeIntervalSince(started))
        // It may have been read again meanwhile.
        guard saved.read[line.id] == read else { return heard }
        saved.heard[line.id, default: [:]][engine.id] = heard
        return heard
    }

    static let realEars: Ears = { file, engine, _ in
        if engine == .cohere { return try await OpenSpeech.transcribe(fileAt: file) }
        if engine == .online { return try await OnlineSpeech.transcribe(fileAt: file) }
        let listener = engine.listener(isLive: false)
        try await SpeechEngine.install(listener)
        return try await AppleTranscriber.transcribe(fileAt: file, with: listener)
    }

    // MARK: The voice test

    var scores: [EngineScore] { saved.scores.sorted { $0.mistakes < $1.mistakes } }

    /// The engine in use before the last test, when the test picked another one.
    var replaced: SpeechEngine? { saved.before.flatMap(SpeechEngine.init).flatMap { $0 == engine ? nil : $0 } }

    func score(of engine: SpeechEngine) -> EngineScore? { saved.scores.first { $0.engine == engine.id } }

    /// How the engine in use did on a set of lines, once it has heard them all.
    func score(of set: ReadingSet) -> EngineScore? {
        let heard = set.lines.compactMap { line in
            saved.heard[line.id]?[engine.id].map { (line: line.text, heard: $0.text, seconds: $0.seconds) }
        }
        return heard.count == set.lines.count ? EngineScore(engine: engine.id, lines: heard) : nil
    }

    /// Has every engine listen to the test's lines, and uses the one that understood them best.
    func compare() async {
        let lines = ReadingSet.test.lines.filter(isRead)
        guard progress == nil, !lines.isEmpty else { return }
        progress = Progress(done: 0, total: 1, what: "Getting ready")
        defer { progress = nil }
        let engines = await engines()
        var scores: [EngineScore] = []
        for (index, engine) in engines.enumerated() {
            progress = Progress(done: index, total: engines.count, what: engine.title)
            // The first use of an engine may need a download from Apple.
            await prepare(engine)
            var results: [(line: String, heard: String, seconds: Double)] = []
            for line in lines {
                // Google takes thirty a minute for free.
                if engine == .online, !isScripted, saved.heard[line.id]?[engine.id] == nil { try? await Task.sleep(for: .seconds(1.5)) }
                var heard = await hear(line, with: engine)
                if heard == nil { heard = await hear(line, with: engine) }
                // One that fails twice on a line doesn't work here.
                guard let heard else { break }
                results.append((line.text, heard.text, heard.seconds))
            }
            if results.count == lines.count, let score = EngineScore(engine: engine.id, lines: results) { scores.append(score) }
        }
        guard !scores.isEmpty else { return }
        saved.scores = scores
        saved.before = engine.id
        save()
        if let best = SpeechEngine(id: EngineScore.pick(scores, current: engine.id)) { set(best) }
        await relearn()
        if !isScripted { await SpeechEngine.letGo(except: [engine, .standard]) }
    }

    private func prepare(_ engine: SpeechEngine) async {
        guard !isScripted else { return }
        if engine == .cohere {
            _ = try? await withTimeLimit(.seconds(120)) { try await OpenSpeech.getReady() }
            return
        }
        guard await !engine.isReady() else { return }
        _ = try? await withTimeLimit(.seconds(120)) { try await SpeechEngine.install(engine.listener(isLive: false)) }
    }

    private var isScripted: Bool {
        #if DEBUG
            ProcessInfo.processInfo.arguments.contains("-uiTestFakes")
        #else
            false
        #endif
    }

    private func set(_ new: SpeechEngine) {
        engine = new
        SpeechEngine.current = new
    }

    /// Switches to another engine by hand.
    func use(_ new: SpeechEngine) async {
        guard new != engine, progress == nil else { return }
        progress = Progress(done: 0, total: 1, what: "Getting \(new.title) ready")
        defer { progress = nil }
        await prepare(new)
        set(new)
        await relearn()
    }

    // MARK: The online engine

    /// Has Google listen from now on, or this device again.
    func listenOnline(_ isOn: Bool) async {
        OnlineSpeech.isOn = isOn
        if isOn {
            if GeminiKey.read() != nil { await use(.online) }
        } else if engine == .online {
            await use(scores.compactMap { SpeechEngine(id: $0.engine) }.first { $0 != .online } ?? .standard)
        }
    }

    // MARK: The open engine

    /// How far the download is, from 0 to 1. Nil when nothing is being fetched.
    private(set) var download: Double?
    private(set) var downloadFailed = false
    private(set) var hasOpenEngine = OpenSpeech.isInstalled
    @ObservationIgnored private var downloading: Task<Void, Never>?
    @ObservationIgnored private var hasTriedOpenEngine = false

    /// The open engine is here and the lines are read, but it never had its turn: something else
    /// was running when the download ended, or the app was closed.
    var openEngineWaits: Bool {
        hasOpenEngine && progress == nil && score(of: SpeechEngine.cohere) == nil && count(of: .test) == ReadingSet.test.lines.count
    }

    /// Gives the open engine its turn, once.
    func tryOpenEngine() async {
        guard openEngineWaits, !hasTriedOpenEngine else { return }
        hasTriedOpenEngine = true
        await compare()
    }

    /// The reading page closed. The engine only stays loaded while something uses it.
    func readingEnds() async { if progress == nil { await OpenSpeech.letGo() } }

    /// Fetches the open engine and, when the test's lines are there, lets it compete at once.
    func addOpenEngine() {
        guard downloading == nil, progress == nil else { return }
        (download, downloadFailed, hasTriedOpenEngine) = (0, false, false)
        downloading = Task {
            do {
                try await OpenSpeech.download { part in Task { @MainActor in if self.download != nil { self.download = part } } }
            } catch {
                downloadFailed = !Task.isCancelled
            }
            hasOpenEngine = OpenSpeech.isInstalled
            (download, downloading) = (nil, nil)
            await tryOpenEngine()
        }
    }

    func stopDownload() { downloading?.cancel() }

    func removeOpenEngine() async {
        guard progress == nil, downloading == nil else { return }
        if engine == .cohere { await use(scores.compactMap { SpeechEngine(id: $0.engine) }.first { $0 != .cohere } ?? .standard) }
        await OpenSpeech.letGo()
        OpenSpeech.remove()
        hasOpenEngine = false
        saved.scores.removeAll { $0.engine == SpeechEngine.cohere.id }
        save()
    }

    // MARK: Learning

    /// Learns the words that the engine in use gets wrong, from every line that was read.
    func learn() async {
        guard progress == nil else { return }
        progress = Progress(done: 0, total: 1, what: "Learning")
        defer { progress = nil }
        await relearn()
    }

    /// Starts from nothing each time, because each engine gets other words wrong.
    private func relearn() async {
        let lines = ([ReadingSet.test] + sets).flatMap(\.lines).filter(isRead)
        var results: [(line: String, heard: String)] = []
        for (index, line) in lines.enumerated() {
            progress = Progress(done: index, total: lines.count, what: "Learning your words")
            // Old recordings only go online for the voice test.
            if engine == .online, saved.heard[line.id]?[engine.id] == nil { continue }
            guard let heard = await hear(line, with: engine) else { continue }
            results.append((line.text, dictionary.correct(heard.text)))
        }
        // Only now, because a word may have been thrown out while the lines were heard.
        var fresh = memory
        fresh.forgetLines()
        fresh.learn(lines: results)
        memory = fresh
        save()
        share()
        await OpenSpeech.letGo()
    }

    private func share() {
        try? DictateLink.place.writeVoice(memory, .app)
        refresh()
    }

    func forget(_ one: Mishearing) {
        memory.forget(one)
        share()
    }

    /// Throws away the recordings and what they taught. What the keyboard learned stays.
    func deleteRecordings() {
        for file in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        where file.pathExtension == "wav" { try? FileManager.default.removeItem(at: file) }
        saved = Saved()
        save()
        memory.forgetLines()
        share()
    }

    // MARK: Correcting

    /// The learned words, ready for the thread that corrects transcripts.
    private final class Corrector: Sendable {
        private struct Held {
            var memory = VoiceMemory()
            var isServingKeyboard = false
        }
        private let held = Mutex(Held())
        private let sense = WordSense(EnglishTyping())

        func use(_ memory: VoiceMemory) { held.withLock { $0.memory = memory } }
        func setServingKeyboard(_ isServing: Bool) { held.withLock { $0.isServingKeyboard = isServing } }

        func correct(_ text: String) -> String {
            let now = held.withLock { $0 }
            return now.isServingKeyboard ? text : now.memory.correct(text, sense: sense).best
        }
    }
}
