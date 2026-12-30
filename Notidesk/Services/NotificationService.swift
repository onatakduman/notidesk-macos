import Foundation
@preconcurrency import UserNotifications
import AppKit
import Observation

/// Raises native macOS notifications (`UNUserNotificationCenter`) for incoming
/// ntfy messages and routes clicks and action buttons back to the app.
///
/// Mirrors the ntfy clients: emoji tags prefix the title, min/low priority
/// messages arrive silently, an image attachment (or the icon) is shown as a
/// thumbnail, and up to three view/http/copy action buttons are offered.
@MainActor
@Observable
final class NotificationService: NSObject, UNUserNotificationCenterDelegate {

    /// Selectable notification sounds: key -> (label, file in /System/Library/Sounds,
    /// nil = silent). Order drives the picker.
    static let sounds: [(key: String, label: String, file: String?)] = [
        ("Default", String(localized: "Default (Glass)"), "Glass"),
        ("Ping", "Ping", "Ping"),
        ("Note", "Tink", "Tink"),
        ("Hero", "Hero", "Hero"),
        ("Submarine", "Submarine", "Submarine"),
        ("Funk", "Funk", "Funk"),
        ("Pop", "Pop", "Pop"),
        ("Purr", "Purr", "Purr"),
        ("Sosumi", "Sosumi", "Sosumi"),
        ("Silent", String(localized: "Silent"), nil),
    ]

    /// Sounds the user imported, kept in sync by AppState.
    var customSounds: [CustomSound] = []

    private func customSound(for key: String?) -> CustomSound? {
        guard let key, key.hasPrefix("custom:") else { return nil }
        return customSounds.first { $0.key == key }
    }

    static func soundEntry(for key: String?) -> (key: String, label: String, file: String?) {
        sounds.first { $0.key.caseInsensitiveCompare(key ?? "") == .orderedSame } ?? sounds[0]
    }

    /// Whether macOS lets Notidesk show notifications.
    enum Permission: Equatable {
        case unknown, notDetermined, denied, authorized
    }

    private(set) var permission: Permission = .unknown
    /// False when the user set the alert style to "None" in System Settings.
    private(set) var alertsVisible = true

    /// Called when a notification body is clicked: (serverUrl, topic).
    @ObservationIgnored var onOpenTopic: ((String, String) -> Void)?
    /// Called when an action button is clicked: (messageId, serverUrl, topic, action index).
    @ObservationIgnored var onAction: ((String, String, String, Int) -> Void)?
    /// Supplies the Authorization header for an image of a message, or nil when the
    /// image isn't on the message's own server.
    @ObservationIgnored var imageAuthorization: ((URL, NtfyMessage) -> String?)?

    @ObservationIgnored private let center = UNUserNotificationCenter.current()
    /// Every registered category. `setNotificationCategories` replaces the whole set, so
    /// it is kept here: re-reading it for each message lost buttons when several arrived
    /// at once.
    @ObservationIgnored private var loggedState = ""
    @ObservationIgnored private var categories: Set<UNNotificationCategory> = []
    @ObservationIgnored private var registered = false

    /// Sets the delegate and asks for permission if the user hasn't decided yet.
    func register() {
        guard !registered else { return }
        registered = true
        center.delegate = self
        Task {
            // Keep earlier categories: notifications still in Notification Center use them.
            let existing = await center.notificationCategories()
            let known = Set(categories.map(\.identifier))
            let added = existing.filter { !known.contains($0.identifier) }
            guard !added.isEmpty else { return }
            categories.formUnion(added)
            center.setNotificationCategories(categories)
        }
        Task { await requestIfNeeded() }
    }

    /// Re-reads the permission (call when the app becomes active: the user may
    /// have changed it in System Settings).
    func refreshPermission() async {
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .notDetermined: permission = .notDetermined
        case .denied: permission = .denied
        case .authorized, .provisional, .ephemeral: permission = .authorized
        @unknown default: permission = .unknown
        }
        alertsVisible = settings.alertStyle != .none
        // Runs whenever the app becomes active; only a change is worth a line.
        let state = "Notifications: permission=\(permission) alertStyle=\(settings.alertStyle.rawValue)"
        if state != loggedState {
            loggedState = state
            Log.info(state)
        }
    }

    func requestIfNeeded() async {
        await refreshPermission()
        guard permission == .notDetermined else { return }
        do {
            _ = try await center.requestAuthorization(options: [.alert, .sound, .badge])
        } catch {
            Log.error("Asking for notification permission failed", error)
        }
        await refreshPermission()
    }

    /// Opens Notidesk's page in System Settings > Notifications.
    func openSystemSettings() {
        let id = Bundle.main.bundleIdentifier ?? "com.onatakduman.notidesk"
        let candidates = [
            "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(id)",
            "x-apple.systempreferences:com.apple.preference.notifications",
        ]
        for s in candidates {
            if let url = URL(string: s), NSWorkspace.shared.open(url) { return }
        }
    }

    /// Shows a local sample notification so the user can check delivery and sound.
    func sendTest(soundKey: String?) {
        var message = NtfyMessage()
        message.id = "test-\(UUID().uuidString)"
        message.time = Int64(Date().timeIntervalSince1970)
        message.event = "message"
        message.topic = "Notidesk"
        message.title = String(localized: "Notifications work")
        message.message = String(localized: "This is how messages from your topics will appear.")
        message.tags = ["white_check_mark"]
        show(message, topicLabel: "Notidesk", soundKey: soundKey)
    }

    // MARK: - Showing

    /// Builds and shows a notification for a message.
    func show(_ message: NtfyMessage, topicLabel: String, soundKey: String?) {
        let content = UNMutableNotificationContent()
        let title = (message.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        content.title = message.emojiPrefix() + (title.isEmpty ? topicLabel : title)
        if !title.isEmpty { content.subtitle = topicLabel }

        var body = message.plainBody
        if body.isEmpty, message.hasAttachment { body = "📎 " + message.attachmentLabel }
        if body.isEmpty { body = String(localized: "New message") }
        if !message.textTags.isEmpty {
            body += "\n" + message.textTags.map { "#" + $0 }.joined(separator: " ")
        }
        content.body = body

        // ntfy: min and low priority arrive quietly, without sound.
        let quiet = message.priority <= 2 || (message.priority < 4 && isBurst())
        if !quiet { content.sound = sound(for: soundKey) }
        content.interruptionLevel = quiet ? .passive : .active
        content.relevanceScore = Double(message.priority) / 5.0
        content.threadIdentifier = Self.threadId(message.serverUrl, message.topic)

        // Actions are looked up in history when clicked, not stored here: their headers
        // may hold secrets, which must not end up in the system's notification database.
        var userInfo = ["messageId": message.id, "serverUrl": message.serverUrl, "topic": message.topic]
        if let click = message.clickURL { userInfo["click"] = click.absoluteString }
        content.userInfo = userInfo
        if let category = registerActions(for: message) { content.categoryIdentifier = category }

        let identifier = message.id.isEmpty ? UUID().uuidString : message.id
        let imageURL: URL? = (message.hasImageAttachment && !message.attachmentExpired)
            ? message.attachmentURL : message.iconURL

        guard let imageURL else {
            deliver(identifier, content)
            return
        }
        let auth = imageAuthorization?(imageURL, message)
        let mime = message.attachment?.type
        Task {
            if let attachment = await Self.downloadAttachment(imageURL, auth: auth, mimeType: mime) {
                content.attachments = [attachment]
            }
            deliver(identifier, content)
        }
    }

    @ObservationIgnored private var recentBanners: [Date] = []

    /// True when several banners were shown in the last seconds. After a night asleep every
    /// missed message had its own banner and sound; the rest now goes to Notification Center.
    private func isBurst() -> Bool {
        recentBanners.removeAll { $0.timeIntervalSinceNow < -15 }
        if recentBanners.count >= 5 { return true }
        recentBanners.append(Date())
        return false
    }

    private func deliver(_ identifier: String, _ content: UNMutableNotificationContent) {
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
        center.add(request) { error in
            if let error { Log.error("Showing a notification failed", error) }
        }
    }

    /// A plain, silent informational notification (e.g. an action that failed).
    func showInfo(title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        deliver(UUID().uuidString, content)
    }

    /// Removes the notifications of messages (ntfy "clear", deleted messages).
    func removeDelivered(messageIds: [String]) {
        let ids = messageIds.filter { !$0.isEmpty }
        if !ids.isEmpty { center.removeDeliveredNotifications(withIdentifiers: ids) }
    }

    /// Removes delivered notifications for a topic (after reading it in the app).
    func removeDelivered(serverUrl: String, topic: String) {
        let thread = Self.threadId(serverUrl, topic)
        center.getDeliveredNotifications { [center] notes in
            let ids = notes.filter { $0.request.content.threadIdentifier == thread }
                .map(\.request.identifier)
            if !ids.isEmpty { center.removeDeliveredNotifications(withIdentifiers: ids) }
        }
    }

    private static func threadId(_ serverUrl: String, _ topic: String) -> String {
        var s = serverUrl.lowercased()
        while s.hasSuffix("/") { s.removeLast() }
        return s + "|" + topic
    }

    /// The notification sound for a key. A sandboxed app can't name system sounds
    /// directly, so the chosen one is copied to the container's Library/Sounds
    /// folder, where `UNNotificationSound(named:)` looks.
    private func sound(for key: String?) -> UNNotificationSound? {
        if let custom = customSound(for: key) {
            guard FileManager.default.fileExists(atPath: SoundLibrary.url(for: custom).path) else { return .default }
            return UNNotificationSound(named: UNNotificationSoundName(custom.fileName))
        }
        if key?.hasPrefix("custom:") == true { return .default }  // removed sound
        let entry = Self.soundEntry(for: key)
        guard let file = entry.file else { return nil }
        let name = "\(file).aiff"
        let fm = FileManager.default
        guard let library = fm.urls(for: .libraryDirectory, in: .userDomainMask).first else { return .default }
        let soundsDir = library.appendingPathComponent("Sounds", isDirectory: true)
        let dest = soundsDir.appendingPathComponent(name)
        if !fm.fileExists(atPath: dest.path) {
            let source = URL(fileURLWithPath: "/System/Library/Sounds/\(name)")
            do {
                try fm.createDirectory(at: soundsDir, withIntermediateDirectories: true)
                try fm.copyItem(at: source, to: dest)
            } catch {
                Log.error("Copying a system sound failed", error)
                return .default
            }
        }
        return UNNotificationSound(named: UNNotificationSoundName(name))
    }

    private static let actionPrefix = "action"

    /// Registers a category with the message's action buttons (max three). A button's
    /// identifier carries the action's index in the message.
    private func registerActions(for message: NtfyMessage) -> String? {
        guard !message.id.isEmpty else { return nil }
        let actions = (message.actions ?? []).enumerated()
            .filter { ActionRunner.isActionable($0.element) }.prefix(3)
        guard !actions.isEmpty else { return nil }
        let buttons = actions.map { index, action in
            UNNotificationAction(identifier: "\(Self.actionPrefix)\(index)", title: ActionRunner.label(for: action),
                                 options: ActionRunner.opensLink(action) ? [.foreground] : [])
        }
        let categoryId = "ntfy." + buttons
            .map { "\($0.identifier)\($0.options.contains(.foreground) ? "f" : ""):\($0.title)" }
            .joined(separator: "|")
        if !categories.contains(where: { $0.identifier == categoryId }) {
            // Every new set of buttons adds one; a server could make them all different.
            if categories.count >= 200 { categories.removeAll() }
            categories.insert(UNNotificationCategory(identifier: categoryId, actions: buttons,
                                                     intentIdentifiers: [], options: []))
            center.setNotificationCategories(categories)
        }
        return categoryId
    }

    /// Limits the whole download, not only the pauses in it: the notification waits for it.
    private static let imageSession: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 20
        return URLSession(configuration: config)
    }()

    /// Downloads an image to a temp file and wraps it as a notification attachment.
    private static func downloadAttachment(_ url: URL, auth: String?, mimeType: String?) async -> UNNotificationAttachment? {
        var request = URLRequest(url: url, timeoutInterval: 15)
        if let auth { request.setValue(auth, forHTTPHeaderField: "Authorization") }
        do {
            let (tempURL, response) = try await imageSession.download(for: request, delegate: RedirectGuard.shared)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) { return nil }
            var ext = url.pathExtension.lowercased()
            if ext.isEmpty || ext.count > 5 {
                let type = (mimeType ?? response.mimeType ?? "image/png").lowercased()
                ext = type.contains("jpeg") ? "jpg" : type.contains("gif") ? "gif"
                    : type.contains("webp") ? "webp" : "png"
            }
            let dest = FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
            try FileManager.default.moveItem(at: tempURL, to: dest)
            return try UNNotificationAttachment(identifier: UUID().uuidString, url: dest)
        } catch {
            Log.error("Loading a notification image failed", error)
            return nil
        }
    }

    /// Plays the preview sound for a key (Settings ▶ button).
    func previewSound(_ key: String?) {
        if let custom = customSound(for: key) {
            NSSound(contentsOf: SoundLibrary.url(for: custom), byReference: true)?.play()
            return
        }
        let entry = Self.soundEntry(for: key)
        guard let file = entry.file, let sound = NSSound(named: NSSound.Name(file)) else { return }
        sound.stop()
        sound.play()
    }

    // MARK: - UNUserNotificationCenterDelegate

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        // Show even while Notidesk is in the foreground, but quiet ones only in the list.
        let quiet = notification.request.content.interruptionLevel == .passive
        completionHandler(quiet ? [.list] : [.banner, .list, .sound])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let userInfo = response.notification.request.content.userInfo
        let actionId = response.actionIdentifier
        let serverUrl = userInfo["serverUrl"] as? String ?? ""
        let topic = userInfo["topic"] as? String ?? ""
        let click = MessageLinks.safeURL(userInfo["click"] as? String)
        let messageId = userInfo["messageId"] as? String

        Task { @MainActor in
            if actionId == UNNotificationDefaultActionIdentifier {
                if let click {
                    MessageLinks.open(click)
                } else {
                    self.onOpenTopic?(serverUrl, topic)
                }
            } else if actionId.hasPrefix(Self.actionPrefix) {
                if let messageId, let index = Int(actionId.dropFirst(Self.actionPrefix.count)) {
                    self.onAction?(messageId, serverUrl, topic, index)
                } else {
                    // Shown by an older version, which stored the action differently.
                    self.onOpenTopic?(serverUrl, topic)
                }
            }
            completionHandler()
        }
    }
}
