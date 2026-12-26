import Foundation

/// Loads and saves subscriptions, message history, and app settings as JSON
/// files under Application Support. Writes are serialized through a lock and
/// written atomically so concurrent callbacks can't corrupt a file.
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
    private let writeLock = NSLock()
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
        write(Self.subscriptionsFile, subscriptions)
    }

    // MARK: - Messages

    func loadMessages() -> [NtfyMessage] { readList(Self.messagesFile) }

    func saveMessages(_ messages: [NtfyMessage]) {
        write(Self.messagesFile, messages)
    }

    // MARK: - Settings

    func loadSettings() -> AppSettings {
        guard let data = try? Data(contentsOf: url(for: Self.settingsFile)) else { return AppSettings() }
        guard let settings = try? decoder.decode(AppSettings.self, from: data) else {
            keepUnreadable(Self.settingsFile)
            return AppSettings()
        }
        return settings
    }

    func saveSettings(_ settings: AppSettings) {
        write(Self.settingsFile, settings)
    }

    // MARK: - Helpers

    /// An item that decodes to nil instead of failing the whole list.
    private struct Lenient<T: Decodable>: Decodable {
        let value: T?
        init(from decoder: Decoder) { value = try? T(from: decoder) }
    }

    /// Reads a saved list. An item that can't be read is left out; it used to empty the
    /// whole list, which the next save then made permanent.
    private func readList<T: Decodable>(_ name: String) -> [T] {
        guard let data = try? Data(contentsOf: url(for: name)) else { return [] }
        let items = (try? decoder.decode([Lenient<T>].self, from: data)) ?? []
        let list = items.compactMap(\.value)
        if items.isEmpty ? data.count > 4 : list.count < items.count { keepUnreadable(name) }
        return list
    }

    /// Keeps a copy of a file that couldn't be (fully) read, before it is overwritten.
    private func keepUnreadable(_ name: String) {
        Log.info("\(name) could not be read completely; keeping a copy")
        let copy = url(for: name + ".unreadable")
        try? FileManager.default.removeItem(at: copy)
        try? FileManager.default.copyItem(at: url(for: name), to: copy)
    }

    private func write<T: Encodable>(_ name: String, _ value: T) {
        writeLock.lock()
        defer { writeLock.unlock() }
        do {
            let data = try encoder.encode(value)
            try data.write(to: url(for: name), options: .atomic)
        } catch {
            Log.error("Writing \(name) failed", error)
        }
    }
}
