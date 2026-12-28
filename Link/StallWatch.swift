#if DEBUG
    import Darwin
    import Foundation

    /// Writes down where the main thread is when it stands still for two seconds. A frozen keyboard
    /// can't tell by itself, and the simulator tests only see that nothing answers.
    enum StallWatch {
        nonisolated(unsafe) private static var main: thread_t = 0

        @MainActor static func start() {
            guard main == 0,
                let folder = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: DictateLink.group)
            else { return }
            main = pthread_mach_thread_np(pthread_self())
            let file = folder.appendingPathComponent("Library/Caches/stalls-\(ProcessInfo.processInfo.processName).log")
            Thread.detachNewThread {
                while true {
                    Thread.sleep(forTimeInterval: 0.5)
                    let answered = DispatchSemaphore(value: 0)
                    DispatchQueue.main.async { answered.signal() }
                    let asked = Date.now
                    // Counted in short waits: while iOS pauses the whole process, these stop too.
                    var waits = 0
                    while answered.wait(timeout: .now() + 0.25) == .timedOut {
                        waits += 1
                        if waits == 8 || waits == 28 || waits == 80 {
                            write("\(asked.formatted(.iso8601)) stuck for \(waits / 4) s\n" + place().joined(separator: "\n"), to: file)
                        }
                    }
                    if waits >= 8 { write("\(Date.now.formatted(.iso8601)) free after \(waits / 4) s", to: file) }
                }
            }
        }

        private static func write(_ words: String, to file: URL) {
            let line = Data((words + "\n").utf8)
            guard let handle = try? FileHandle(forWritingTo: file) else { return _ = try? line.write(to: file) }
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: line)
        }

        /// The functions the main thread is in, innermost first.
        private static func place() -> [String] {
            #if arch(arm64)
                let most = 48
                // Made first: with the main thread stopped, memory may be locked.
                let found = UnsafeMutablePointer<UInt>.allocate(capacity: most)
                defer { found.deallocate() }
                var state = arm_thread_state64_t()
                var size = mach_msg_type_number_t(MemoryLayout<arm_thread_state64_t>.size / MemoryLayout<natural_t>.size)
                var count = 0
                guard thread_suspend(main) == KERN_SUCCESS else { return ["can't look"] }
                let result = withUnsafeMutablePointer(to: &state) {
                    $0.withMemoryRebound(to: natural_t.self, capacity: Int(size)) {
                        thread_get_state(main, thread_state_flavor_t(ARM_THREAD_STATE64), $0, &size)
                    }
                }
                if result == KERN_SUCCESS {
                    found[0] = UInt(state.__pc)
                    found[1] = UInt(state.__lr)
                    count = 2
                    var frame = UInt(state.__fp)
                    while count < most, frame % 8 == 0, let pointer = UnsafePointer<UInt>(bitPattern: frame) {
                        found[count] = pointer[1]
                        count += 1
                        guard pointer[0] > frame else { break }
                        frame = pointer[0]
                    }
                }
                thread_resume(main)
                return (0..<count).map { index in
                    var info = Dl_info()
                    guard dladdr(UnsafeRawPointer(bitPattern: found[index]), &info) != 0 else { return "    ?" }
                    let image = info.dli_fname.map { URL(fileURLWithPath: String(cString: $0)).lastPathComponent } ?? "?"
                    return "    \(image) \(info.dli_sname.map { String(cString: $0) } ?? "?")"
                }
            #else
                return ["only on Apple chips"]
            #endif
        }
    }
#endif
