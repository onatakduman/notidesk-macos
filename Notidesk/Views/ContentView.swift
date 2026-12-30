import SwiftUI

struct ContentView: View {
    @Environment(AppState.self) private var app
    @Environment(\.openSettings) private var openSettings
    @State private var columnVisibility: NavigationSplitViewVisibility = .all

    var body: some View {
        @Bindable var app = app
        NavigationSplitView(columnVisibility: $columnVisibility) {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 220, ideal: 260, max: 340)
        } detail: {
            TopicFeedView()
                .searchable(text: $app.searchText, isPresented: $app.isSearchFocused, placement: .toolbar,
                            prompt: Text("Search messages"))
                .navigationTitle(app.selectedSubscription?.displayLabel ?? String(localized: "All notifications"))
                .navigationSubtitle(subtitle)
                .toolbar { toolbarContent }
        }
        .sheet(item: $app.activeSheet) { sheet in
            switch sheet {
            case .subscribe:
                SubscribeSheet(editing: nil)
            case .editSubscription(let sub):
                SubscribeSheet(editing: sub)
            case .publish(let file):
                SendSheet(server: app.selectedSubscription?.serverUrl ?? app.settings.defaultServerUrl,
                          topic: app.selectedSubscription?.topic, file: file)
            case .connectAgent(let sub):
                AgentSheet(topic: sub)
            }
        }
        .confirmationDialog(
            "Unsubscribe from \(app.pendingUnsubscribe?.displayLabel ?? "")?",
            isPresented: Binding(get: { app.pendingUnsubscribe != nil },
                                 set: { if !$0 { app.pendingUnsubscribe = nil } }),
            presenting: app.pendingUnsubscribe
        ) { sub in
            Button("Unsubscribe", role: .destructive) { app.unsubscribe(sub) }
        } message: { _ in
            Text("Its messages are removed from this Mac. You can subscribe again at any time.")
        }
        .confirmationDialog(
            deleteTitle,
            isPresented: Binding(get: { app.pendingDelete != nil },
                                 set: { if !$0 { app.pendingDelete = nil } }),
            presenting: app.pendingDelete
        ) { messages in
            Button("Delete", role: .destructive) { app.manager.deleteMessages(messages) }
        } message: { _ in
            Text("They are removed from this Mac. This can't be undone.")
        }
        #if DEBUG
        .task {
            // Screenshot/testing aid: `-NotideskShowSettings YES` opens Settings at launch.
            if UserDefaults.standard.bool(forKey: "NotideskShowSettings") { openSettings() }
            // `-NotideskShowAgentSheet YES` opens Connect an Agent.
            if UserDefaults.standard.bool(forKey: "NotideskShowAgentSheet") { app.activeSheet = .connectAgent(nil) }
        }
        #endif
    }

    private var deleteTitle: String {
        let count = app.pendingDelete?.count ?? 0
        return count == 1 ? String(localized: "Delete 1 message?") : String(localized: "Delete \(count) messages?")
    }

    private var subtitle: String {
        if let sub = app.selectedSubscription {
            switch app.manager.status(for: sub) {
            case .connected: return sub.hostLabel + (sub.isMuted ? String(localized: " · Muted") : "")
            case .connecting: return String(localized: "Connecting to \(sub.hostLabel)…")
            case .error: return String(localized: "Can't reach \(sub.hostLabel)")
            case .disconnected: return String(localized: "Disconnected")
            }
        }
        let count = app.manager.subscriptions.count
        return count == 1 ? String(localized: "1 topic") : String(localized: "\(count) topics")
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            Button {
                app.present(.publish(file: nil))
            } label: {
                Label("Publish", systemImage: "square.and.pencil")
            }
            .help("Publish a notification (⇧⌘N)")

            if let sub = app.selectedSubscription {
                Button {
                    app.manager.setMuted(sub, !sub.isMuted)
                } label: {
                    Label(sub.isMuted ? "Unmute" : "Mute",
                          systemImage: sub.isMuted ? "bell.slash" : "bell")
                }
                .help(sub.isMuted ? "Notifications for this topic are off" : "Mute this topic")

                TopicMenu(sub: sub)
            } else {
                Menu {
                    Button("Mark All as Read") { app.markAllRead() }
                        .disabled(app.totalUnread == 0)
                    Button("Connect an Agent…") { app.present(.connectAgent(nil)) }
                    Divider()
                    // Only what is shown: a search used to be ignored here.
                    Button(app.isSearching ? "Delete Found Messages…" : "Clear All Messages…", role: .destructive) {
                        app.confirmDelete(app.currentMessages)
                    }
                    .disabled(app.currentMessages.isEmpty)
                } label: {
                    Label("More", systemImage: "ellipsis.circle")
                }
                .help("More")
            }
        }
    }
}

/// Everything you can do with one topic. Used in the toolbar, the menu bar and the
/// sidebar's context menu, so all offer the same commands.
struct TopicMenuItems: View {
    @Environment(AppState.self) private var app
    let sub: Subscription

    var body: some View {
        // While searching in this topic, only what was found.
        let found = app.isSearching && app.selectedSubscription?.id == sub.id
        let messages = found ? app.currentMessages
            : app.manager.messages(serverUrl: sub.serverUrl, topic: sub.topic)
        Button("Edit Topic…") { app.present(.editSubscription(sub)) }
        Button(sub.isMuted ? "Unmute Notifications" : "Mute Notifications") {
            app.manager.setMuted(sub, !sub.isMuted)
        }
        Divider()
        Button("Send Test Notification") { app.sendTest(sub) }
        Button("Connect an Agent…") { app.present(.connectAgent(sub)) }
        Button("Copy Topic URL") {
            if let url = app.topicURL(sub) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(url.absoluteString, forType: .string)
            }
        }
        Button("Open in Browser") {
            if let url = app.topicURL(sub) { NSWorkspace.shared.open(url) }
        }
        Divider()
        Button(found ? "Delete Found Messages…" : "Clear Messages…") {
            ShowMainWindow.shared.action?()
            app.confirmDelete(messages)
        }
        .disabled(messages.isEmpty)
        Button("Unsubscribe…", role: .destructive) {
            ShowMainWindow.shared.action?()
            app.pendingUnsubscribe = sub
        }
    }
}

private struct TopicMenu: View {
    let sub: Subscription

    var body: some View {
        Menu {
            TopicMenuItems(sub: sub)
        } label: {
            Label("Topic", systemImage: "ellipsis.circle")
        }
        .help("Topic options")
    }
}

struct SidebarView: View {
    @Environment(AppState.self) private var app

    private var selectionBinding: Binding<NavSelection?> {
        Binding(
            get: { app.selection },
            set: { if let sel = $0 { app.select(sel) } }
        )
    }

    var body: some View {
        List(selection: selectionBinding) {
            allRow.tag(NavSelection.all)

            Section("Topics") {
                if app.manager.subscriptions.isEmpty {
                    Text("No topics yet")
                        .foregroundStyle(.secondary)
                        .selectionDisabled()
                }
                ForEach(app.manager.subscriptions) { sub in
                    topicRow(sub).tag(NavSelection.topic(sub.id))
                        .contextMenu {
                            TopicMenuItems(sub: sub)
                        }
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) { footer }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Button {
                app.present(.subscribe)
            } label: {
                Label("Subscribe to Topic", systemImage: "plus")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(Brand.teal)
            .controlSize(.large)
            .help("Subscribe to a topic (⌘N)")

            SettingsLink {
                Label("Settings", systemImage: "gearshape").labelStyle(.iconOnly)
                    .frame(width: 20)
            }
            .controlSize(.large)
            .help("Notidesk Settings (⌘,)")
        }
        .padding(10)
    }

    private var allRow: some View {
        HStack(spacing: 10) {
            Image(systemName: "tray.full.fill")
                .foregroundStyle(.white)
                .frame(width: 28, height: 28)
                .background(Brand.green, in: RoundedRectangle(cornerRadius: 7))
            VStack(alignment: .leading, spacing: 1) {
                Text("All notifications").fontWeight(.medium)
                Text("Every topic").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if app.totalUnread > 0 { UnreadBadge(count: app.totalUnread) }
        }
        .padding(.vertical, 2)
    }

    private func topicRow(_ sub: Subscription) -> some View {
        let unread = app.unread(for: sub)
        let status = app.manager.status(for: sub)
        return HStack(spacing: 10) {
            ZStack(alignment: .bottomTrailing) {
                TopicAvatar(sub)
                Circle()
                    .fill(Brand.statusColor(status))
                    .frame(width: 9, height: 9)
                    .overlay(Circle().stroke(Color(NSColor.windowBackgroundColor), lineWidth: 1.5))
                    .offset(x: 3, y: 3)
                    .accessibilityElement()
                    .accessibilityLabel(statusHelp(sub, status))
            }
            .help(statusHelp(sub, status))
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(sub.displayLabel).fontWeight(unread > 0 ? .semibold : .medium).lineLimit(1)
                    if sub.isMuted {
                        Image(systemName: "bell.slash.fill")
                            .font(.caption2).foregroundStyle(.secondary)
                            .help("Muted")
                    }
                }
                Text(sub.hostLabel).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if unread > 0 { UnreadBadge(count: unread) }
        }
        .padding(.vertical, 2)
    }

    private func statusHelp(_ sub: Subscription, _ status: ConnectionStatus) -> String {
        switch status {
        case .connected: return String(localized: "Connected")
        case .connecting: return String(localized: "Connecting…")
        case .disconnected: return String(localized: "Disconnected")
        case .error: return app.manager.lastErrors[sub.id].map { String(localized: "Connection error: \($0)") } ?? String(localized: "Connection error")
        }
    }

}

private struct UnreadBadge: View {
    let count: Int
    var body: some View {
        Text(count > 99 ? "99+" : "\(count)")
            .font(.caption2).fontWeight(.semibold)
            .foregroundStyle(.white)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(Brand.teal, in: Capsule())
            .accessibilityLabel("\(count) unread")
    }
}
