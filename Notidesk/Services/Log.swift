import AppKit
import MetricKit

/// A small log file on this Mac (Application Support › Diagnostics › notidesk.log). The app
/// never sends it anywhere: the user copies it from Settings › About › Diagnostics when
/// reporting a problem. Never write topic names, message text, link paths or credentials here.
///
/// The Windows app has the same log (`Services/Log.cs`). The sandbox hides macOS's own
/// crash reports from the app, so a crash is noted by `CrashRecord` and, where the user
/// shares crashes with developers, by MetricKit.
enum Log {
    private static let maxBytes = 512 * 1024
    private static let lock = NSLock()
    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS xxx"
        return f
    }()

    /// The folder holding the log, or nil if it can't be created.
    static let folder: URL? = {
        let url = PersistenceService.dataFolder.appendingPathComponent("Diagnostics", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            return url
        } catch {
            NSLog("%@", "Notidesk: no log folder: \(error.localizedDescription)")
            return nil
        }
    }()

    static var currentFile: URL? { folder?.appendingPathComponent("notidesk.log") }
    private static var previousFile: URL? { folder?.appendingPathComponent("notidesk.old.log") }
    /// Exists while the app runs (it holds the process ID); still there after a crash.
    private static var runningFile: URL? { folder?.appendingPathComponent("running") }

    static func info(_ text: String) { write("INFO ", text) }

    static func error(_ context: String, _ error: Error) { write("ERROR", "\(context): \(describe(error))") }

    private static func write(_ level: String, _ text: String) {
        NSLog("%@", "Notidesk: \(text)")
        lock.lock()
        defer { lock.unlock() }
        guard let file = currentFile else { return }
        let fm = FileManager.default
        if let size = (try? fm.attributesOfItem(atPath: file.path))?[.size] as? Int, size > maxBytes,
           let old = previousFile {
            try? fm.removeItem(at: old)
            try? fm.moveItem(at: file, to: old)
        }
        append("\(formatter.string(from: Date())) \(level) \(text)\n", to: file)
    }

    private static func append(_ line: String, to file: URL) {
        if let handle = try? FileHandle(forWritingTo: file) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: Data(line.utf8))
        } else {
            try? Data(line.utf8).write(to: file)
        }
    }

    /// Domain and code of an error and its cause. Only network errors keep their text and
    /// server name: other descriptions can quote file names, and `userInfo` whole links.
    private static func describe(_ error: Error) -> String {
        if let refused = error as? ServerError { return "HTTP \(refused.status)" }
        let e = error as NSError
        var text = "\(e.domain) \(e.code)"
        if e.domain == NSURLErrorDomain {
            text += " \(e.localizedDescription)"
            if let host = (e.userInfo[NSURLErrorFailingURLErrorKey] as? URL)?.host { text += " (\(host))" }
        }
        if let cause = e.userInfo[NSUnderlyingErrorKey] as? NSError { text += " < \(cause.domain) \(cause.code)" }
        return text
    }

    // MARK: - Start, exit and crashes

    @MainActor private static var crashReports: CrashReports?

    /// Notes the start of this run and, after an unclean exit, that the last one didn't end normally.
    @MainActor static func start() {
        guard crashReports == nil else { return }
        let previous = runningFile.flatMap { try? String(contentsOf: $0, encoding: .utf8) }
        if let marker = runningFile {
            try? Data(String(ProcessInfo.processInfo.processIdentifier).utf8).write(to: marker)
        }
        info("Started: \(summary)")
        if let previous, !isRunning(previous) {
            info("The previous run did not exit normally (crash, forced close or power loss).")
        }
        if let folder, let crash = CrashRecord.start(path: folder.appendingPathComponent("crash").path) {
            info("The previous run crashed with signal " + crash)
        }
        NSSetUncaughtExceptionHandler { exception in
            Log.info("Uncaught exception \(exception.name.rawValue): \((exception.reason ?? "").prefix(300))\n"
                     + exception.callStackSymbols.prefix(40).joined(separator: "\n"))
        }
        let reports = CrashReports()
        crashReports = reports
        MXMetricManager.shared.add(reports)
    }

    /// "Restart Now" starts the new copy while the old one is still closing.
    @MainActor private static func isRunning(_ pid: String) -> Bool {
        guard let id = Int32(pid), id != ProcessInfo.processInfo.processIdentifier,
              let app = NSRunningApplication(processIdentifier: id) else { return false }
        return app.bundleIdentifier == Bundle.main.bundleIdentifier
    }

    /// Marks a normal exit, so the next start doesn't report a crash.
    static func stop() {
        info("Exiting")
        guard let marker = runningFile,
              (try? String(contentsOf: marker, encoding: .utf8)) == String(ProcessInfo.processInfo.processIdentifier)
        else { return }
        try? FileManager.default.removeItem(at: marker)
    }

    // MARK: - Report

    static var appVersion: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "1.0") (\(info?["CFBundleVersion"] as? String ?? "1"))"
    }

    static var systemVersion: String { "macOS \(ProcessInfo.processInfo.operatingSystemVersionString)" }

    /// App, macOS and architecture, as shown at the top of a report.
    private static var summary: String {
        #if arch(arm64)
        let arch = "arm64"
        #else
        let arch = "x86_64"
        #endif
        let language = Bundle.main.preferredLocalizations.first ?? "?"
        return "Notidesk \(appVersion), \(systemVersion), \(arch), \(language)"
    }

    /// The text the user copies into a problem report: the environment and the end of the log.
    static func report() -> String {
        lock.lock()
        defer { lock.unlock() }
        let log = [previousFile, currentFile].compactMap { $0 }
            .compactMap { try? Data(contentsOf: $0) }
            .map { String(decoding: $0, as: UTF8.self) }.joined()
        let max = 59_000 // fits in a GitHub issue
        return summary + "\n\n" + (log.count <= max ? log : "…\n" + log.suffix(max))
    }
}

/// Writes what macOS recorded about earlier crashes and hangs into the log. macOS hands it
/// over at a later start, sometimes only after hours. Nothing is sent.
private final class CrashReports: NSObject, MXMetricManagerSubscriber {
    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        for payload in payloads {
            for crash in payload.crashDiagnostics ?? [] {
                var text = "macOS recorded a crash of version \(crash.applicationVersion) before \(payload.timeStampEnd):"
                if let type = crash.exceptionType { text += " exception \(type)" }
                if let code = crash.exceptionCode { text += " code \(code)" }
                if let signal = crash.signal { text += " signal \(signal)" }
                if let reason = crash.terminationReason { text += " | \(reason)" }
                Log.info(text + Self.frames(crash.callStackTree))
            }
            for hang in payload.hangDiagnostics ?? [] {
                Log.info("macOS recorded a hang of \(hang.hangDuration) in version \(hang.applicationVersion)"
                         + Self.frames(hang.callStackTree))
            }
        }
    }

    /// The crashed thread as "binary +offset" lines, which `atos` turns into names with the
    /// build's dSYM.
    private static func frames(_ tree: MXCallStackTree) -> String {
        guard let json = try? JSONSerialization.jsonObject(with: tree.jsonRepresentation()) as? [String: Any],
              let stacks = json["callStacks"] as? [[String: Any]],
              let stack = stacks.first(where: { $0["threadAttributed"] as? Bool == true }) ?? stacks.first
        else { return "" }
        var lines = "", seen = Set<String>()
        var next = (stack["callStackRootFrames"] as? [[String: Any]])?.first
        while let frame = next, lines.count < 6000 {
            let name = frame["binaryName"] as? String ?? "?"
            lines += "\n    \(name) +\(frame["offsetIntoBinaryTextSegment"] ?? "?")"
            if seen.insert(name).inserted, let uuid = frame["binaryUUID"] { lines += " (\(uuid))" }
            next = (frame["subFrames"] as? [[String: Any]])?.first
        }
        return lines
    }
}
