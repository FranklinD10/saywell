import DictationCore
import FluidAudio
import Foundation

/// Cohere Transcribe 2.0 Nano, an open speech engine that runs on the device, as Apple's do. It
/// reads a recording once it is over. The app downloads its files, once, into the folder it shares
/// with the keyboard.
enum OpenSpeech {
    struct NotInstalled: Error {}

    /// What the download takes.
    static let size = "430 MB"

    private static let repo = Repo.cohereTranscribe2NanoCoreml

    private static let home: URL = {
        let shared = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: DictateLink.group)
        return (shared?.appendingPathComponent("Library/Application Support", isDirectory: true) ?? .applicationSupportDirectory)
            .appendingPathComponent("Engines", isDirectory: true)
    }()

    /// Written last, so that a download that broke off doesn't count.
    private static var mark: URL { home.appendingPathComponent("cohere-nano.complete") }

    static var isInstalled: Bool { FileManager.default.fileExists(atPath: mark.path) }

    /// Fetches the files. Goes on where an earlier try stopped.
    static func download(_ report: @escaping @Sendable (Double) -> Void) async throws {
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var folder = home
        try? folder.setResourceValues(values)
        // The second half of its progress is for loading, which happens later.
        try await ModelHub.download(repo, to: home, variant: "base") { report(min(1, $0.fractionCompleted * 2)) }
        try Data().write(to: mark)
    }

    static func remove() {
        try? FileManager.default.removeItem(at: mark)
        try? FileManager.default.removeItem(at: home)
    }

    /// Loads the engine ahead of the first words. The first time on a device iOS has to prepare it,
    /// which takes far longer than later.
    static func getReady() async throws { _ = try await Holder.shared.models() }

    static func letGo() async { await Holder.shared.letGo() }

    /// What was said, from sound at 16,000 samples a second.
    static func transcribe(_ samples: [Float]) async throws -> String {
        guard !samples.isEmpty else { return "" }
        let models = try await Holder.shared.models()
        // "Clean" leaves out fillers and false starts.
        let result = try await CoherePipeline().transcribeLong(
            audio: samples, models: models, language: .english, transcriptMode: .clean, skipSilentWindows: true)
        return result.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func transcribe(fileAt url: URL) async throws -> String {
        try await transcribe(samples(of: url))
    }

    /// The sound of a file, 16,000 samples a second.
    static func samples(of url: URL) throws -> [Float] { try AudioConverter().resampleAudioFile(url) }

    /// The engine while it is loaded.
    private actor Holder {
        static let shared = Holder()
        private var loading: Task<CoherePipeline.LoadedModels, any Error>?

        func models() async throws -> CoherePipeline.LoadedModels {
            if let loading { return try await loading.value }
            guard isInstalled else { throw NotInstalled() }
            let folder = home.appendingPathComponent(repo.folderName, isDirectory: true)
            let task = Task {
                // Never the graphics chip: that takes far more memory than a keyboard gets.
                try await CoherePipeline.loadModels(
                    encoderDir: folder, decoderDir: folder, vocabDir: folder, model: .transcribe2Nano,
                    computeUnits: .cpuAndNeuralEngine, wordTimestamps: false)
            }
            loading = task
            do {
                return try await task.value
            } catch {
                loading = nil
                throw error
            }
        }

        func letGo() { loading = nil }
    }
}
