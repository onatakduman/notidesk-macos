import Foundation
import SwiftUI
import AppKit
import Observation

/// Sheets presented over the main window.
enum ActiveSheet: Identifiable {
    case subscribe
    case editSubscription(Subscription)
    case publish
    case connectAgent(Subscription?)

    var id: String {
        switch self {
        case .subscribe: return "subscribe"
        case .editSubscription(let sub): return "edit-\(sub.id)"
        case .publish: return "publish"
        case .connectAgent(let sub): return "agent-\(sub?.id ?? "new")"
        }
    }
}

/// Which sidebar entry is selected.
enum NavSelection: Hashable {
    case all
    case topic(String)  // subscription id
}

/// Central app coordinator. Owns the services and the shell UI state (sidebar
/// selection, unread badges), wires incoming messages to the notification
/// pipeline, and persists settings changes.
@MainActor
@Observable
final class AppState {
    @ObservationIgnored let persistence: PersistenceService
    let manager: SubscriptionManager
    let notifications: NotificationService
    let supporter = SupporterStore()

    var settings: AppSettings
    var selection: NavSelection = .all
    /// The sheet shown over the main window (also driven by menu commands).
    var activeSheet: ActiveSheet?
    /// Text typed in the toolbar search field; filters the feed.
    var searchText = ""
    var unreadCounts: [String: Int] = [:] {
        didSet { updateBadge() }
    }

    init() {
        let persistence = PersistenceService()
        self.persistence = persistence
        self.settings = persistence.loadSettings()
        self.manager = SubscriptionManager(persistence: persistence)
        self.notifications = NotificationService()

        manager.credentialsProvider = { [weak self] in self?.settings.credentials ?? [] }
        manager.onMessage = { [weak self] msg in self?.handleIncoming(msg) }
        notifications.onOpenTopic = { [weak self] server, topic in self?.openTopic(server: server, topic: topic) }
        notifications.authHeaderProvider = { [weak self] server in self?.authHeader(for: server) }

        notifications.customSounds = settings.customSounds
        notifications.register()
        manager.initialize(maxHistory: settings.maxHistory)
        LoginItemService.setEnabled(settings.launchAtLogin)

        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                await self.notifications.refreshPermission()
                self.markSelectionRead()
            }
        }
    }

    // MARK: - Incoming messages

    private func handleIncoming(_ message: NtfyMessage) {
        let sub = subscription(server: message.serverUrl, topic: message.topic)

        // Unread badge unless the topic is on screen right now.
        if let sub {
            let onScreen = NSApp.isActive && selection == .topic(sub.id) && MainWindowTracker.shared.isVisible
            if !onScreen { unreadCounts[sub.id, default: 0] += 1 }
        }

        guard settings.notificationsEnabled,
              message.priority >= settings.minNotificationPriority,
              sub?.isMuted != true else { return }

        notifications.show(message, topicLabel: sub?.displayLabel ?? message.topic,
                           soundKey: settings.soundKey(forPriority: message.priority))
    }

    private func subscription(server: String, topic: String) -> Subscription? {
        manager.subscriptions.first {
            $0.topic == topic && ServerCredential.sameServer($0.serverUrl, server)
        }
    }

    /// The Authorization header used for a server: a subscription's own auth
    /// first, then a saved account.
    func authHeader(for server: String) -> String? {
        if let header = manager.subscriptions
            .first(where: { ServerCredential.sameServer($0.serverUrl, server) && $0.authMode != .none })?
            .authorizationHeader() { return header }
        return settings.credentials
            .first { ServerCredential.sameServer($0.serverUrl, server) }?
            .authorizationHeader()
    }

    // MARK: - Selection

    func select(_ sel: NavSelection) {
        selection = sel
        markSelectionRead()
    }

    /// Opens the main window on a topic (notification click).
    func openTopic(server: String, topic: String) {
        if let sub = subscription(server: server, topic: topic) {
            select(.topic(sub.id))
        }
        ShowMainWindow.shared.action?()
    }

    func markSelectionRead() {
        guard case .topic(let id) = selection else { return }
        unreadCounts[id] = nil
        if let sub = selectedSubscription {
            notifications.removeDelivered(serverUrl: sub.serverUrl, topic: sub.topic)
        }
    }

    var selectedSubscription: Subscription? {
        if case .topic(let id) = selection {
            return manager.subscriptions.first { $0.id == id }
        }
        return nil
    }

    var currentMessages: [NtfyMessage] {
        // manager.messages is newest first (ntfy web/Android order); the
        // "Message order" setting can flip it to oldest on top.
        let all = manager.messages
        let filtered: [NtfyMessage]
        if let sub = selectedSubscription {
            filtered = all.filter {
                $0.topic == sub.topic && ServerCredential.sameServer($0.serverUrl, sub.serverUrl)
            }
        } else {
            filtered = all
        }
        let matching = filterBySearch(filtered)
        return settings.newestFirst ? matching : matching.reversed()
    }

    var isSearching: Bool {
        !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Keeps messages whose title, body, tags or topic contain every word of
    /// the search text (case- and diacritic-insensitive).
    private func filterBySearch(_ messages: [NtfyMessage]) -> [NtfyMessage] {
        let words = searchText
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)
        guard !words.isEmpty else { return messages }
        var labels: [String: String] = [:]
        for sub in manager.subscriptions { labels[sub.topic] = sub.displayLabel }
        return messages.filter { message in
            let haystack = [message.title ?? "", message.message ?? "",
                            (message.tags ?? []).joined(separator: " "),
                            message.topic, labels[message.topic] ?? ""]
                .joined(separator: "\n")
            return words.allSatisfy {
                haystack.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil
            }
        }
    }

    func unread(for sub: Subscription) -> Int { unreadCounts[sub.id] ?? 0 }

    var totalUnread: Int { unreadCounts.values.reduce(0, +) }

    private func updateBadge() {
        let total = unreadCounts.values.reduce(0, +)
        NSApp?.dockTile.badgeLabel = total > 0 ? String(total) : nil
    }

    // MARK: - Topic actions

    func clearCurrent() {
        if let sub = selectedSubscription {
            manager.clearMessages(serverUrl: sub.serverUrl, topic: sub.topic)
        } else {
            manager.clearHistory()
        }
    }

    func sendTest(_ sub: Subscription) {
        Task {
            await manager.publishQuick(
                serverUrl: sub.serverUrl, topic: sub.topic,
                message: String(localized: "This is a test notification sent from Notidesk."),
                title: String(localized: "Test"), priority: 3, tags: "white_check_mark", own: false)
        }
    }

    func unsubscribe(_ sub: Subscription) {
        manager.clearMessages(serverUrl: sub.serverUrl, topic: sub.topic)
        manager.removeSubscription(sub)
        unreadCounts[sub.id] = nil
        if selectedSubscription?.id == sub.id { selection = .all }
    }

    /// The topic's web URL, e.g. https://ntfy.sh/alerts.
    func topicURL(_ sub: Subscription) -> URL? {
        var base = sub.serverUrl
        while base.hasSuffix("/") { base.removeLast() }
        return URL(string: "\(base)/\(sub.topic)")
    }

    // MARK: - Settings

    var colorScheme: ColorScheme? {
        switch settings.theme {
        case "Light": return .light
        case "Dark": return .dark
        default: return nil
        }
    }

    /// Mutates settings, applies side effects, and persists.
    func updateSettings(_ mutate: (inout AppSettings) -> Void) {
        let previous = settings
        mutate(&settings)
        if settings.maxHistory != previous.maxHistory {
            manager.updateMaxHistory(settings.maxHistory)
        }
        if settings.launchAtLogin != previous.launchAtLogin {
            LoginItemService.setEnabled(settings.launchAtLogin)
        }
        TrayConfig.shared.minimizeToTrayOnClose = settings.minimizeToTrayOnClose
        notifications.customSounds = settings.customSounds
        persistSettings()
    }

    func persistSettings() {
        let snapshot = settings
        Task.detached { [persistence] in persistence.saveSettings(snapshot) }
    }

    // MARK: - Custom sounds

    /// Imports an audio file and selects it as the notification sound.
    func addCustomSound(from url: URL) throws {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let sound = try SoundLibrary.importSound(from: url)
        updateSettings {
            $0.customSounds.append(sound)
            $0.notificationSound = sound.key
        }
    }

    func removeCustomSound(_ sound: CustomSound) {
        SoundLibrary.delete(sound)
        updateSettings {
            $0.customSounds.removeAll { $0.id == sound.id }
            if $0.notificationSound == sound.key { $0.notificationSound = "Default" }
            if $0.highPrioritySound == sound.key { $0.highPrioritySound = "" }
        }
    }

    // MARK: - Shutdown

    func shutdown() {
        manager.stopAll()
        manager.flushMessages()
        persistence.saveSettings(settings)
    }
}

/// Lets non-SwiftUI callers (notification clicks, dock reopen) bring the window forward.
@MainActor
final class ShowMainWindow {
    static let shared = ShowMainWindow()
    var action: (() -> Void)?
    private init() {}
}
