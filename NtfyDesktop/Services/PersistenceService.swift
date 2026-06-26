import Foundation

/// Loads and saves subscriptions, message history, and app settings as JSON
/// files under Application Support. Writes are serialized through a lock and
/// written atomically so concurrent callbacks can't corrupt a file.
final class PersistenceService: @unchecked Sendable {
    private static let subscriptionsFile = "subscriptions.json"
    private static let messagesFile = "messages.json"
    private static let settingsFile = "settings.json"

    private let folder: URL
    private let writeLock = NSLock()
    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }()
    private let decoder = JSONDecoder()

    init() {
        let base = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first ?? FileManager.default.temporaryDirectory
        let bundleId = Bundle.main.bundleIdentifier ?? "com.onatakduman.ntfydesktop"
        folder = base.appendingPathComponent(bundleId, isDirectory: true)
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
        guard let data = try? Data(contentsOf: url(for: Self.settingsFile)),
              let settings = try? decoder.decode(AppSettings.self, from: data) else {
            return AppSettings()
        }
        return settings
    }

    func saveSettings(_ settings: AppSettings) {
        write(Self.settingsFile, settings)
    }

    // MARK: - Helpers

    private func readList<T: Decodable>(_ name: String) -> [T] {
        guard let data = try? Data(contentsOf: url(for: name)),
              let list = try? decoder.decode([T].self, from: data) else {
            return []
        }
        return list
    }

    private func write<T: Encodable>(_ name: String, _ value: T) {
        writeLock.lock()
        defer { writeLock.unlock() }
        do {
            let data = try encoder.encode(value)
            try data.write(to: url(for: name), options: .atomic)
        } catch {
            NSLog("Persistence write \(name) failed: \(error.localizedDescription)")
        }
    }
}
