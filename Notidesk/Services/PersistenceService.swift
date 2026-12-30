import Foundation

/// Loads and saves subscriptions, message history, and app settings as JSON
/// files under Application Support. Writes run one after another on a background queue,
/// in the order they were asked for, and are atomic: an older copy can't end up on disk
/// after a newer one, and a crash can't leave half a file.
final class PersistenceService: @unchecked Sendable {
    private static let subscriptionsFile = "subscriptions.json"
    private static let messagesFile = "messages.json"
    private static let settingsFile = "settings.json"

    /// Where the app keeps its data (Application Support, inside the sandbox container).
    static let dataFolder: URL = {
        let base = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent(Bundle.main.bundleIdentifier ?? "com.onatakduman.notidesk", isDirectory: true)
    }()

    private let folder = PersistenceService.dataFolder
    private let queue = DispatchQueue(label: "Notidesk.Persistence", qos: .utility)
    private static let backupSuffix = ".bak"
    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }()
    private let decoder = JSONDecoder()

    init() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private func url(for name: String) -> URL { folder.appendingPathComponent(name) }

    // MARK: - Subscriptions

    func loadSubscriptions() -> [Subscription] { readList(Self.subscriptionsFile) }

    func saveSubscriptions(_ subscriptions: [Subscription]) {
        write(Self.subscriptionsFile, subscriptions, keepBackup: true)
    }

    // MARK: - Messages

    func loadMessages() -> [NtfyMessage] { readList(Self.messagesFile) }

    func saveMessages(_ messages: [NtfyMessage]) {
        write(Self.messagesFile, messages, keepBackup: false)
    }

    // MARK: - Settings

    func loadSettings() -> AppSettings {
        if let data = try? Data(contentsOf: url(for: Self.settingsFile)) {
            if let settings = try? decoder.decode(AppSettings.self, from: data) { return settings }
            keepUnreadable(Self.settingsFile)
        }
        return restore(Self.settingsFile) { try? self.decoder.decode(AppSettings.self, from: $0) } ?? AppSettings()
    }

    func saveSettings(_ settings: AppSettings) {
        write(Self.settingsFile, settings, keepBackup: true)
    }

    /// Returns when everything asked for so far is on disk (before the app quits).
    func waitForWrites() { queue.sync {} }

    // MARK: - Helpers

    /// An item that decodes to nil instead of failing the whole list.
    private struct Lenient<T: Decodable>: Decodable {
        let value: T?
        init(from decoder: Decoder) { value = try? T(from: decoder) }
    }

    /// Reads a saved list. An item that can't be read is left out; it used to empty the
    /// whole list, which the next save then made permanent.
    private func readList<T: Decodable>(_ name: String) -> [T] {
        func items(_ data: Data) -> [Lenient<T>]? { try? decoder.decode([Lenient<T>].self, from: data) }
        if let data = try? Data(contentsOf: url(for: name)) {
            if let read = items(data) {
                let list = read.compactMap(\.value)
                if list.count < read.count { keepUnreadable(name) }
                return list
            }
            keepUnreadable(name)
        }
        return restore(name) { items($0)?.compactMap(\.value) } ?? []
    }

    /// Reads the backup of a file that is missing or damaged, and puts it back in place, or
    /// the next save would back up the damaged file over the good copy.
    private func restore<T>(_ name: String, _ read: (Data) -> T?) -> T? {
        let backup = url(for: name + Self.backupSuffix)
        guard let data = try? Data(contentsOf: backup), let value = read(data) else { return nil }
        Log.info("\(name) was restored from its backup")
        try? data.write(to: url(for: name), options: .atomic)
        return value
    }

    /// Keeps a copy of a file that couldn't be (fully) read, before it is overwritten.
    private func keepUnreadable(_ name: String) {
        Log.info("\(name) could not be read completely; keeping a copy")
        let copy = url(for: name + ".unreadable")
        try? FileManager.default.removeItem(at: copy)
        try? FileManager.default.copyItem(at: url(for: name), to: copy)
    }

    private func write<T: Encodable>(_ name: String, _ value: T, keepBackup: Bool) {
        queue.async { [self] in
            do {
                let data = try encoder.encode(value)
                let file = url(for: name)
                if keepBackup, FileManager.default.fileExists(atPath: file.path) {
                    let backup = url(for: name + Self.backupSuffix)
                    try? FileManager.default.removeItem(at: backup)
                    try? FileManager.default.copyItem(at: file, to: backup)
                }
                try data.write(to: file, options: .atomic)
            } catch {
                Log.error("Writing \(name) failed", error)
            }
        }
    }
}
