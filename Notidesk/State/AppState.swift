import Foundation
import SwiftUI
import AppKit
import Observation

/// Sheets presented over the main window.
enum ActiveSheet: Identifiable {
    case subscribe
    case editSubscription(Subscription)
    /// With a file already attached if one was dropped or chosen.
    case publish(file: URL?)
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

/// An unsent message in a topic's compose bar.
struct Draft: Equatable {
    var text = ""
    var title = ""
    var tags = ""
    var priority = 3
    var error: String?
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
    let loginItem = LoginItemService()

    var settings: AppSettings
    var selection: NavSelection = .all
    /// The sheet shown over the main window (also driven by menu commands).
    var activeSheet: ActiveSheet?
    /// Waiting for the user to confirm: a topic to leave, or messages to delete.
    var pendingUnsubscribe: Subscription?
    var pendingDelete: [NtfyMessage]?
    /// Every topic's unsent message, by subscription id. One text for all of them sent what
    /// was typed for one topic to another.
    var drafts: [String: Draft] = [:]
    /// Text typed in the toolbar search field; filters the feed.
    var searchText = ""
    var isSearchFocused = false
    var unreadCounts: [String: Int] = [:] {
        didSet { updateBadge() }
    }

    /// Keeps macOS from slowing down the app's network and timers while no window is open
    /// (App Nap): messages came late. The Mac itself may still sleep.
    @ObservationIgnored private let activity = ProcessInfo.processInfo.beginActivity(
        options: .userInitiatedAllowingIdleSystemSleep, reason: "Receiving notifications")

    init() {
        Log.start() // first, so that problems while loading are logged
        let persistence = PersistenceService()
        self.persistence = persistence
        self.settings = persistence.loadSettings()
        self.manager = SubscriptionManager(persistence: persistence)
        self.notifications = NotificationService()

        manager.credentialsProvider = { [weak self] in self?.settings.credentials ?? [] }
        manager.onMessages = { [weak self] messages in self?.handleIncoming(messages) }
        manager.onDeleted = { [weak self] messages in self?.messagesDeleted(messages) }
        notifications.onOpenTopic = { [weak self] server, topic in self?.openTopic(server: server, topic: topic) }
        notifications.onAction = { [weak self] id, server, topic, index in
            self?.runNotificationAction(messageId: id, server: server, topic: topic, index: index)
        }
        notifications.imageAuthorization = { [weak self] url, message in
            self?.manager.authorization(for: url, of: message)
        }

        notifications.customSounds = settings.customSounds
        notifications.register()
        manager.initialize(maxHistory: settings.maxHistory)

        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.loginItem.refresh()
                await self.notifications.refreshPermission()
                self.mainWindowShown()
                await self.supporter.loadIfNeeded()
            }
        }
        NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.mainWindowShown() }
        }
    }

    // MARK: - Incoming messages

    private func handleIncoming(_ messages: [NtfyMessage]) {
        let windowInFront = NSApp.isActive && MainWindowTracker.shared.isVisible
        var unread = unreadCounts
        for message in messages {
            let sub = subscription(server: message.serverUrl, topic: message.topic)

            // Unread badge unless the topic is on screen right now.
            if let sub, !(windowInFront && selection == .topic(sub.id)) {
                unread[sub.id, default: 0] += 1
            }

            guard settings.notificationsEnabled,
                  message.priority >= settings.minNotificationPriority,
                  sub?.isMuted != true else { continue }

            notifications.show(message, topicLabel: sub?.displayLabel ?? message.topic,
                               soundKey: settings.soundKey(forPriority: message.priority))
        }
        if unread != unreadCounts { unreadCounts = unread }
    }

    /// The topic on screen counts as read. Not when only Settings is open: that marked
    /// messages read that nobody had seen.
    private func mainWindowShown() {
        guard NSApp.isActive, MainWindowTracker.shared.isVisible else { return }
        markSelectionRead()
    }

    /// Deleted messages lose their notifications, and a topic can't have more unread
    /// messages than messages.
    private func messagesDeleted(_ deleted: [NtfyMessage]) {
        notifications.removeDelivered(messageIds: deleted.map(\.id))
        var unread = unreadCounts
        for sub in manager.subscriptions where unread[sub.id] != nil {
            let left = manager.messages(serverUrl: sub.serverUrl, topic: sub.topic).count
            unread[sub.id] = left == 0 ? nil : min(unread[sub.id] ?? 0, left)
        }
        if unread != unreadCounts { unreadCounts = unread }
    }

    // MARK: - Message actions

    /// Runs a message's action button. Returns why it failed, or nil. With `clear` set,
    /// a successful action also removes the message's notification.
    func run(_ action: NtfyAction, of message: NtfyMessage) async -> String? {
        switch await ActionRunner.run(action) {
        case .done:
            if action.clear == true { notifications.removeDelivered(messageIds: [message.id]) }
            return nil
        case .failed(let reason):
            return reason
        case .ignored:
            return nil
        }
    }

    private func runNotificationAction(messageId: String, server: String, topic: String, index: Int) {
        guard let message = manager.message(id: messageId, serverUrl: server),
              let actions = message.actions, actions.indices.contains(index) else {
            openTopic(server: server, topic: topic)  // no longer in history
            return
        }
        let action = actions[index]
        Task {
            guard let reason = await run(action, of: message) else { return }
            notifications.showInfo(
                title: String(localized: "\(ActionRunner.label(for: action)) failed"), body: reason)
        }
    }

    private func subscription(server: String, topic: String) -> Subscription? {
        manager.subscriptions.first {
            $0.topic == topic && ServerCredential.sameServer($0.serverUrl, server)
        }
    }

    // MARK: - Selection

    func select(_ sel: NavSelection) {
        selection = sel
        markSelectionRead()
    }

    /// Opens the main window on a topic (notification click).
    func openTopic(server: String, topic: String) {
        searchText = "" // or the message could be hidden by an old search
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

    /// "Mark All as Read".
    func markAllRead() {
        for sub in manager.subscriptions where unread(for: sub) > 0 {
            notifications.removeDelivered(serverUrl: sub.serverUrl, topic: sub.topic)
        }
        unreadCounts = [:]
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
    /// the search text (see `MessageSearch`).
    private func filterBySearch(_ messages: [NtfyMessage]) -> [NtfyMessage] {
        let terms = MessageSearch.terms(searchText)
        guard !terms.isEmpty else { return messages }
        var labels: [String: String] = [:]
        for sub in manager.subscriptions { labels[sub.topic] = sub.displayLabel }
        return messages.filter {
            MessageSearch.matches($0, terms: terms, topicLabel: labels[$0.topic])
        }
    }

    func unread(for sub: Subscription) -> Int { unreadCounts[sub.id] ?? 0 }

    var totalUnread: Int { unreadCounts.values.reduce(0, +) }

    private func updateBadge() {
        let total = unreadCounts.values.reduce(0, +)
        NSApp?.dockTile.badgeLabel = total > 0 ? String(total) : nil
    }

    // MARK: - Topic actions

    /// Asks before deleting: there is no way to get messages back.
    func confirmDelete(_ messages: [NtfyMessage]) {
        if !messages.isEmpty { pendingDelete = messages }
    }

    /// Opens a sheet over the main window, unless one is open: replacing it would throw away
    /// what was typed.
    func present(_ sheet: ActiveSheet) {
        ShowMainWindow.shared.action?()
        if activeSheet == nil { activeSheet = sheet } else { NSSound.beep() }
    }

    func sendTest(_ sub: Subscription) {
        Task {
            let result = await manager.publishQuick(
                serverUrl: sub.serverUrl, topic: sub.topic,
                message: String(localized: "This is a test notification sent from Notidesk."),
                title: String(localized: "Test"), priority: 3, tags: "white_check_mark", own: false)
            if !result.success {
                notifications.showInfo(title: String(localized: "The test notification wasn't sent"),
                                       body: result.error ?? "")
            }
        }
    }

    func unsubscribe(_ sub: Subscription) {
        manager.deleteMessages(manager.messages(serverUrl: sub.serverUrl, topic: sub.topic))
        manager.removeSubscription(sub)
        unreadCounts[sub.id] = nil
        drafts[sub.id] = nil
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
        TrayConfig.shared.minimizeToTrayOnClose = settings.minimizeToTrayOnClose
        notifications.customSounds = settings.customSounds
        persistSettings()
    }

    func persistSettings() { persistence.saveSettings(settings) }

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
        manager.save()
        persistence.saveSettings(settings)
        persistence.waitForWrites()
    }
}

/// Lets non-SwiftUI callers (notification clicks, dock reopen) bring the window forward.
@MainActor
final class ShowMainWindow {
    static let shared = ShowMainWindow()
    var action: (() -> Void)?
    private init() {}
}
