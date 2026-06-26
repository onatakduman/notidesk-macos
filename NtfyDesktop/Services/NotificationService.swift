import Foundation
import UserNotifications
import AppKit

/// Raises native macOS notifications (`UNUserNotificationCenter`) for incoming
/// ntfy messages, applies the configured sound, attaches icon/image previews and
/// "view" action buttons, and routes activation (clicking a notification or its
/// action buttons) back to the app.
final class NotificationService: NSObject, UNUserNotificationCenterDelegate {

    /// Selectable notification sounds: key -> (display label, system sound file
    /// name in /System/Library/Sounds, nil = silent). Order drives the dropdown.
    static let sounds: [(key: String, label: String, file: String?)] = [
        ("Default", "Default (Glass)", "Glass"),
        ("Ping", "Ping", "Ping"),
        ("Note", "Note (Tink)", "Tink"),
        ("Hero", "Hero", "Hero"),
        ("Submarine", "Submarine", "Submarine"),
        ("Funk", "Funk", "Funk"),
        ("Sosumi", "Sosumi", "Sosumi"),
        ("Silent", "Silent", nil),
    ]

    static func soundEntry(for key: String?) -> (key: String, label: String, file: String?) {
        sounds.first { $0.key.caseInsensitiveCompare(key ?? "") == .orderedSame } ?? sounds[0]
    }

    /// Called on the main thread when a notification (or its action) is activated.
    /// Used to bring the main window forward.
    var onActivate: (() -> Void)?

    private let center = UNUserNotificationCenter.current()
    private var categories: [String: UNNotificationCategory] = [:]
    private var registered = false

    /// Sets the delegate and requests authorization. Call once at startup.
    func register() {
        guard !registered else { return }
        registered = true
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound, .badge]) { granted, error in
            if let error { NSLog("Notification authorization failed: \(error.localizedDescription)") }
            _ = granted
        }
    }

    /// Builds and shows a notification for the given message.
    func show(_ message: NtfyMessage, soundKey: String?) {
        let content = UNMutableNotificationContent()
        content.title = message.emojiPrefix() + message.displayTitle
        content.body = message.displayBody.isEmpty ? message.topic : message.displayBody
        if message.hasTags {
            content.subtitle = message.tagsDisplay
        }

        // Sound: silent or the system default chime (macOS plays the user's chosen
        // notification sound for `.default`). The picker also drives the preview.
        let entry = NotificationService.soundEntry(for: soundKey)
        content.sound = entry.file == nil ? nil : .default

        // Stash routing info read back on activation.
        var userInfo: [String: Any] = ["topic": message.topic]
        if message.hasClick, let click = message.click {
            userInfo["click"] = click
        }

        // "view"/"http" action buttons run on activation.
        var actionMeta: [String: [String: String]] = [:]
        if message.hasActions, let actions = message.actions {
            var buttons: [UNNotificationAction] = []
            for action in actions where buttons.count < 3 {
                guard ActionRunner.isActionable(action), let urlString = action.url else { continue }
                let id = "action\(buttons.count)"
                actionMeta[id] = [
                    "type": (action.action ?? "").lowercased(),
                    "url": urlString,
                    "method": action.method ?? "",
                    "body": action.body ?? "",
                ]
                buttons.append(UNNotificationAction(identifier: id,
                                                    title: action.label ?? "Open",
                                                    options: [.foreground]))
            }
            if !buttons.isEmpty {
                let categoryId = "ntfy.actions.\(abs(actionMeta.description.hashValue))"
                let category = UNNotificationCategory(identifier: categoryId,
                                                      actions: buttons,
                                                      intentIdentifiers: [],
                                                      options: [])
                categories[categoryId] = category
                center.setNotificationCategories(Set(categories.values))
                content.categoryIdentifier = categoryId
                userInfo["actions"] = actionMeta
            }
        }
        content.userInfo = userInfo

        // Best-effort image: attachment image preferred, else the icon.
        let imageURL = message.hasImageAttachment ? message.attachmentURL : message.iconURL
        if let imageURL {
            downloadAttachment(imageURL) { [weak self] attachment in
                if let attachment { content.attachments = [attachment] }
                self?.deliver(content)
            }
        } else {
            deliver(content)
        }
    }

    private func deliver(_ content: UNMutableNotificationContent) {
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        center.add(request) { error in
            if let error { NSLog("Show notification failed: \(error.localizedDescription)") }
        }
    }

    /// Downloads a remote image to a temp file and wraps it as an attachment.
    private func downloadAttachment(_ url: URL, completion: @escaping (UNNotificationAttachment?) -> Void) {
        let task = URLSession.shared.downloadTask(with: url) { tempURL, _, _ in
            guard let tempURL else { completion(nil); return }
            let ext = url.pathExtension.isEmpty ? "png" : url.pathExtension
            let dest = FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString)
                .appendingPathExtension(ext)
            do {
                try FileManager.default.moveItem(at: tempURL, to: dest)
                let attachment = try UNNotificationAttachment(identifier: UUID().uuidString, url: dest)
                completion(attachment)
            } catch {
                completion(nil)
            }
        }
        task.resume()
    }

    /// Plays the preview sound for a key (used by the Settings ▶ button).
    func previewSound(_ key: String?) {
        let entry = NotificationService.soundEntry(for: key)
        guard let file = entry.file else { return }
        if let sound = NSSound(named: NSSound.Name(file)) {
            sound.stop()
            sound.play()
        }
    }

    // MARK: - UNUserNotificationCenterDelegate

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        // Show even while the app is in the foreground.
        completionHandler([.banner, .list, .sound])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let userInfo = response.notification.request.content.userInfo

        DispatchQueue.main.async { [weak self] in
            self?.onActivate?()

            if response.actionIdentifier == UNNotificationDefaultActionIdentifier {
                if let click = userInfo["click"] as? String { Self.open(click) }
            } else if let actions = userInfo["actions"] as? [String: [String: String]],
                      let meta = actions[response.actionIdentifier] {
                if meta["type"] == "http" {
                    ActionRunner.performHTTP(urlString: meta["url"], method: meta["method"], body: meta["body"])
                } else if let url = meta["url"] {
                    Self.open(url)
                }
            }
            completionHandler()
        }
    }

    private static func open(_ urlString: String) {
        guard let url = URL(string: urlString), url.scheme != nil else { return }
        NSWorkspace.shared.open(url)
    }
}
