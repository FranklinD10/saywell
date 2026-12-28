import AVFAudio
import Speech

/// What the keyboard needs from iOS before it can record or ask an AI. Every answer comes from
/// another process, which can take seconds when the iPad is busy, so they are fetched ahead and
/// away from the main thread. The keys never wait for one.
struct Readiness: Sendable {
    /// The user allowed the microphone in the app, and the speech model runs on this device.
    var canRecord = false
    var hasApple = false
    var hasGemini = false
    /// There is an AI to change the tone with.
    var canRewrite = false

    @concurrent static func look() async -> Readiness {
        var found = Readiness()
        found.canRecord = AVAudioApplication.shared.recordPermission == .granted && SpeechTranscriber.isAvailable
        found.hasApple = AppleRewriter.isAvailable
        found.hasGemini = Brain.geminiClient() != nil
        found.canRewrite = found.hasApple || found.hasGemini
        #if DEBUG
            if Scripted.isOn { found.canRewrite = true }
            if Scripted.listens { found.canRecord = true }
        #endif
        return found
    }
}
