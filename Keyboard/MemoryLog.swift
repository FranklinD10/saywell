import Foundation
import os

/// Notes how much memory the keyboard holds and how much more iOS will let it
/// take, at each step of a dictation. iOS closes a keyboard that goes over its limit, and Apple
/// publishes no number for it, so this is how to find out how close the keyboard runs.
///
/// The lines go to `Library/Caches/memory.log` in the shared folder, where the app's Checks
/// screen reads them.
enum MemoryLog {
    /// Writes one line: the moment, memory in use, the most in use so far, and what is left.
    static func note(_ moment: String) {
        let now = reading()
        let low = lowest.map { min($0, now.available) } ?? now.available
        lowest = nil
        let line = String(
            format: "%@ %@ used=%.1f peak=%.1f left=%.1f lowest-left=%.1f limit=%.1f\n",
            Date.now.formatted(.iso8601), moment, now.used, now.peak, now.available, low, now.used + now.available)
        guard let file else { return }
        if let handle = try? FileHandle(forWritingTo: file) {
            defer { try? handle.close() }
            // A log nobody collected stops growing.
            guard (try? handle.seekToEnd()) ?? 0 < 500_000 else { return }
            try? handle.write(contentsOf: Data(line.utf8))
        } else {
            try? Data(line.utf8).write(to: file)
        }
    }

    /// Memory in use, and how much more iOS will let the keyboard take, in megabytes.
    static var room: (used: Double, left: Double) {
        let now = reading()
        #if targetEnvironment(simulator)
            // iOS sets no limit there.
            return (now.used, 1_000)
        #else
            return (now.used, now.available)
        #endif
    }

    /// Memory in use and what iOS allows, in a few words.
    static var summary: String {
        let now = reading()
        return String(format: "Memory %.0f of %.0f MB, most %.0f", now.used, now.used + now.available, now.peak)
    }

    /// Called twice a second while the keyboard is up, so a short spike between notes is caught.
    static func sample() {
        let available = megabytes(UInt64(os_proc_available_memory()))
        lowest = min(lowest ?? available, available)
    }

    nonisolated(unsafe) private static var lowest: Double?

    private static let file = FileManager.default
        .containerURL(forSecurityApplicationGroupIdentifier: DictateLink.group)?
        .appendingPathComponent("Library/Caches/memory.log")

    private static func megabytes(_ bytes: UInt64) -> Double { Double(bytes) / 1_048_576 }

    /// What iOS counts against the keyboard (its footprint), the highest that has been, and
    /// how much more it may take before it is closed. All in MB.
    private static func reading() -> (used: Double, peak: Double, available: Double) {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        let available = megabytes(UInt64(os_proc_available_memory()))
        guard result == KERN_SUCCESS else { return (0, 0, available) }
        return (megabytes(info.phys_footprint), megabytes(UInt64(max(0, info.ledger_phys_footprint_peak))), available)
    }
}
