import Foundation
import SwiftUI
import Observation

/// Which sidebar entry is selected.
enum NavSelection: Hashable {
    case all
    case topic(String)  // subscription id
}

/// Central app coordinator. Owns the services and the shell UI state (sidebar
/// selection, unread badges, settings pane), wires incoming messages to the
/// notification pipeline, and persists settings changes.
@MainActor
@Observable
final class AppState {
    @ObservationIgnored let persistence: PersistenceService
    let manager: SubscriptionManager
    @ObservationIgnored let notifications: NotificationService
    let supporter = SupporterStore()

    var settings: AppSettings
    var selection: NavSelection = .all
    var showSettings = false
    var unreadCounts: [String: Int] = [:]

    init() {
        let persistence = PersistenceService()
        self.persistence = persistence
        self.settings = persistence.loadSettings()
        self.manager = SubscriptionManager(persistence: persistence)
        self.notifications = NotificationService()

        manager.credentialsProvider = { [weak self] in self?.settings.credentials ?? [] }
        manager.onMessage = { [weak self] msg in self?.handleIncoming(msg) }
        notifications.onActivate = { ShowMainWindow.shared.action?() }

        notifications.register()
        manager.initialize(maxHistory: settings.maxHistory)
        LoginItemService.setEnabled(settings.launchAtLogin)
        #if DEBUG
        // Screenshot/testing aid: `-NotideskShowSettings YES` opens Settings at launch.
        if UserDefaults.standard.bool(forKey: "NotideskShowSettings") { showSettings = true }
        #endif
    }

    // MARK: - Incoming messages

    private func handleIncoming(_ message: NtfyMessage) {
        // Unread badges for topics that aren't currently being viewed.
        if let sub = manager.subscriptions.first(where: {
            $0.topic == message.topic && ServerCredential.sameServer($0.serverUrl, message.serverUrl)
        }) {
            if selection != .topic(sub.id) || showSettings {
                unreadCounts[sub.id, default: 0] += 1
            }
        }

        guard settings.notificationsEnabled else { return }
        guard message.priority >= settings.minNotificationPriority else { return }

        // Per-topic mute.
        let muted = manager.subscriptions.contains {
            $0.topic == message.topic &&
            ServerCredential.sameServer($0.serverUrl, message.serverUrl) && $0.isMuted
        }
        if muted { return }

        notifications.show(message, soundKey: settings.notificationSound)
    }

    // MARK: - Selection

    func select(_ sel: NavSelection) {
        selection = sel
        showSettings = false
        if case .topic(let id) = sel { unreadCounts[id] = nil }
    }

    var selectedSubscription: Subscription? {
        if case .topic(let id) = selection {
            return manager.subscriptions.first { $0.id == id }
        }
        return nil
    }

    var currentMessages: [NtfyMessage] {
        // manager.messages is newest-first; show chronologically (oldest at top).
        let all = manager.messages
        let filtered: [NtfyMessage]
        if let sub = selectedSubscription {
            filtered = all.filter {
                $0.topic == sub.topic && ServerCredential.sameServer($0.serverUrl, sub.serverUrl)
            }
        } else {
            filtered = all
        }
        return filtered.reversed()
    }

    var windowTitle: String {
        if let sub = selectedSubscription { return "\(sub.displayLabel) — Notidesk" }
        return "Notidesk"
    }

    func unread(for sub: Subscription) -> Int { unreadCounts[sub.id] ?? 0 }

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
                message: "This is a test notification sent from Notidesk.",
                title: "Test", priority: 3, tags: "white_check_mark", own: false)
        }
    }

    func unsubscribe(_ sub: Subscription) {
        manager.clearMessages(serverUrl: sub.serverUrl, topic: sub.topic)
        manager.removeSubscription(sub)
        if selectedSubscription?.id == sub.id { selection = .all }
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
        persistSettings()
    }

    func persistSettings() {
        let snapshot = settings
        Task.detached { [persistence] in persistence.saveSettings(snapshot) }
    }

    // MARK: - Shutdown

    func shutdown() {
        manager.stopAll()
        manager.flushMessages()
        persistence.saveSettings(settings)
    }
}

/// Lets non-SwiftUI callers (notification taps, dock reopen) bring the window forward.
final class ShowMainWindow {
    static let shared = ShowMainWindow()
    var action: (() -> Void)?
    private init() {}
}
