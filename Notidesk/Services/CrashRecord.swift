import Foundation

/// Writes where the app crashed into a small file, from inside the crash. The next start
/// copies it into the log. macOS hands its own crash record to an app late, and not at all
/// when the user doesn't share crashes with developers.
///
/// macOS still writes its normal crash report: the handler returns, and the same fault
/// then ends the app the default way. Everything the handler touches is set up beforehand,
/// because a crashed process can't safely allocate memory.
enum CrashRecord {
    // Constant initial values only: the handler must not run a lazy initializer.
    nonisolated(unsafe) private static var fd: Int32 = -1
    nonisolated(unsafe) private static var frames: UnsafeMutablePointer<UnsafeMutableRawPointer?>?
    private static let maxFrames: Int32 = 48

    /// Returns what the last crash left in `path`, and starts watching for the next one.
    static func start(path: String) -> String? {
        var record: String?
        if let text = try? String(contentsOfFile: path, encoding: .utf8), !text.isEmpty { record = text }

        fd = open(path, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return record }
        let buffer = UnsafeMutablePointer<UnsafeMutableRawPointer?>.allocate(capacity: Int(maxFrames))
        buffer.initialize(repeating: nil, count: Int(maxFrames))
        frames = buffer
        _ = backtrace(buffer, maxFrames) // loads what it needs now

        var action = sigaction()
        action.__sigaction_u.__sa_sigaction = { signal, info, _ in CrashRecord.write(signal, info) }
        action.sa_flags = SA_SIGINFO
        for signal in 1..<NSIG where isWatched(signal) { sigaction(signal, &action, nil) }
        return record
    }

    private static func isWatched(_ signal: Int32) -> Bool {
        switch signal {
        case SIGSEGV, SIGBUS, SIGILL, SIGTRAP, SIGABRT, SIGFPE: return true
        default: return false
        }
    }

    private static func write(_ signal: Int32, _ info: UnsafeMutablePointer<siginfo_t>?) {
        // Back to the default first, or the fault would come back here forever. macOS
        // ignores SA_RESETHAND for SIGTRAP and SIGILL, which is how Swift crashes.
        for number in 1..<NSIG where isWatched(number) { Darwin.signal(number, SIG_DFL) }
        alarm(3) // never hang here instead of crashing
        var digits: (UInt8, UInt8, UInt8) = (48 + UInt8(signal / 10), 48 + UInt8(signal % 10), 10)
        _ = Darwin.write(fd, &digits, 3)
        if let frames {
            let count = backtrace(frames, maxFrames)
            backtrace_symbols_fd(frames, count, fd)
        }
        alarm(0)
        // Sent by another process: nothing would raise it again after returning.
        if let sender = info?.pointee.si_pid, sender != 0, sender != getpid() { raise(signal) }
    }
}
