import Foundation

/// Runs the rules and the checks once on a made-up message. What they need is only prepared when it is
/// first used, and that takes a moment which nobody should have to wait for.
public enum WarmUp {
    public static func run() async {
        let raw = "um hey I can't come to the the meeting at 7 tonight sorry"
        _ = SpokenCommand.find(in: raw, own: [])
        let tidied = await CleanupPipeline(cleaner: nil).run(raw) { _ in }.text
        _ = Rewrite.acceptTone(
            original: tidied, rewritten: "Good evening, I am unable to attend the meeting at 7 tonight.", style: .formal)
    }
}
