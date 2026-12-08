import Foundation

/// Application-wide settings persisted to disk.
struct AppSettings: Codable {
    /// Saved server credentials, used as fallback auth (Settings > Authentication).
    var credentials: [ServerCredential] = []
    /// Default server pre-filled when adding a subscription or publishing.
    var defaultServerUrl: String = "https://ntfy.sh"
    /// Raise notifications for incoming messages.
    var notificationsEnabled: Bool = true
    /// Hide to the menu bar instead of quitting when the window is closed.
    var minimizeToTrayOnClose: Bool = true
    /// Maximum number of messages retained in local history.
    var maxHistory: Int = 1000
    /// App theme: "Default", "Light", or "Dark".
    var theme: String = "Default"
    /// Notification sound key (see `NotificationService.sounds`).
    var notificationSound: String = "Default"
    /// Sound for high and urgent priority messages; empty uses `notificationSound`.
    var highPrioritySound: String = ""
    /// Sounds the user imported; their keys are `custom:<file>`.
    var customSounds: [CustomSound] = []
    /// Only raise a notification for messages with priority >= this value (1-5).
    var minNotificationPriority: Int = 1
    /// Start ntfy automatically when the user logs in.
    var launchAtLogin: Bool = false
    /// Show the newest message at the top of the feed (false: oldest on top, like a chat).
    var newestFirst: Bool = true

    init() {}

    /// The sound key for a message of the given priority.
    func soundKey(forPriority priority: Int) -> String {
        priority >= 4 && !highPrioritySound.isEmpty ? highPrioritySound : notificationSound
    }

    // Tolerant decoding so new fields don't break older settings files.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        credentials = try c.decodeIfPresent([ServerCredential].self, forKey: .credentials) ?? []
        defaultServerUrl = try c.decodeIfPresent(String.self, forKey: .defaultServerUrl) ?? "https://ntfy.sh"
        notificationsEnabled = try c.decodeIfPresent(Bool.self, forKey: .notificationsEnabled) ?? true
        minimizeToTrayOnClose = try c.decodeIfPresent(Bool.self, forKey: .minimizeToTrayOnClose) ?? true
        maxHistory = try c.decodeIfPresent(Int.self, forKey: .maxHistory) ?? 1000
        theme = try c.decodeIfPresent(String.self, forKey: .theme) ?? "Default"
        notificationSound = try c.decodeIfPresent(String.self, forKey: .notificationSound) ?? "Default"
        highPrioritySound = try c.decodeIfPresent(String.self, forKey: .highPrioritySound) ?? ""
        customSounds = try c.decodeIfPresent([CustomSound].self, forKey: .customSounds) ?? []
        minNotificationPriority = try c.decodeIfPresent(Int.self, forKey: .minNotificationPriority) ?? 1
        launchAtLogin = try c.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? false
        newestFirst = try c.decodeIfPresent(Bool.self, forKey: .newestFirst) ?? true
    }
}
