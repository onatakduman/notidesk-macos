import SwiftUI

struct ContentView: View {
    @Environment(AppState.self) private var app

    @State private var showSubscribe = false
    @State private var showSend = false
    @State private var editingSubscription: Subscription?
    @State private var columnVisibility: NavigationSplitViewVisibility = .all

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            SidebarView(
                onSubscribe: { editingSubscription = nil; showSubscribe = true },
                onEdit: { sub in editingSubscription = sub; showSubscribe = true }
            )
            .navigationSplitViewColumnWidth(min: 240, ideal: 280, max: 360)
        } detail: {
            Group {
                if app.showSettings {
                    SettingsView()
                } else {
                    TopicFeedView(onPublish: { showSend = true })
                }
            }
            .navigationTitle(app.showSettings ? "Settings" : (app.selectedSubscription?.displayLabel ?? "All notifications"))
            .toolbar { toolbarContent }
        }
        .sheet(isPresented: $showSubscribe) {
            SubscribeSheet(editing: editingSubscription)
        }
        .sheet(isPresented: $showSend) {
            SendSheet(server: app.selectedSubscription?.serverUrl ?? app.settings.defaultServerUrl,
                      topic: app.selectedSubscription?.topic)
        }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup {
            Button {
                editingSubscription = nil
                showSubscribe = true
            } label: {
                Label("Subscribe to topic", systemImage: "plus.circle")
            }
            .help("Subscribe to a topic")

            Button {
                showSend = true
            } label: {
                Label("Publish", systemImage: "paperplane")
            }
            .help("Publish a notification")

            if let sub = app.selectedSubscription {
                topicMenu(sub)
            }

            Spacer()

            Button {
                app.showSettings = true
            } label: {
                Label("Settings", systemImage: "gearshape")
            }
            .help("Settings")
        }
    }

    private func topicMenu(_ sub: Subscription) -> some View {
        Menu {
            Button(sub.isMuted ? "Unmute notifications" : "Mute notifications") {
                app.manager.setMuted(sub, !sub.isMuted)
            }
            Button("Edit subscription…") {
                editingSubscription = sub
                showSubscribe = true
            }
            Button("Send test notification") { app.sendTest(sub) }
            Button("Clear messages") {
                app.manager.clearMessages(serverUrl: sub.serverUrl, topic: sub.topic)
            }
            Divider()
            Button("Unsubscribe", role: .destructive) { app.unsubscribe(sub) }
        } label: {
            Label("Topic actions", systemImage: "ellipsis.circle")
        }
    }
}

struct SidebarView: View {
    @Environment(AppState.self) private var app
    let onSubscribe: () -> Void
    let onEdit: (Subscription) -> Void

    private var selectionBinding: Binding<NavSelection?> {
        Binding(
            get: { app.showSettings ? nil : app.selection },
            set: { if let sel = $0 { app.select(sel) } }
        )
    }

    var body: some View {
        List(selection: selectionBinding) {
            allRow.tag(NavSelection.all)

            if !app.manager.subscriptions.isEmpty {
                Section("Subscribed topics") {
                    ForEach(app.manager.subscriptions) { sub in
                        topicRow(sub).tag(NavSelection.topic(sub.id))
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) {
            Button(action: onSubscribe) {
                Label("Subscribe to topic", systemImage: "plus")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(Brand.teal)
            .padding(10)
        }
    }

    private var allRow: some View {
        HStack(spacing: 10) {
            Image(systemName: "bell.fill")
                .foregroundStyle(.white)
                .frame(width: 28, height: 28)
                .background(Brand.green, in: RoundedRectangle(cornerRadius: 7))
            VStack(alignment: .leading, spacing: 1) {
                Text("All notifications").fontWeight(.medium)
                Text("Every subscribed topic")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }

    private func topicRow(_ sub: Subscription) -> some View {
        let unread = app.unread(for: sub)
        return HStack(spacing: 10) {
            ZStack(alignment: .bottomTrailing) {
                Text(avatarLetter(sub))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 28, height: 28)
                    .background(Brand.avatarColor(for: sub.topic), in: RoundedRectangle(cornerRadius: 7))
                Circle()
                    .fill(Brand.statusColor(app.manager.status(for: sub)))
                    .frame(width: 8, height: 8)
                    .overlay(Circle().stroke(Color(NSColor.windowBackgroundColor), lineWidth: 1.5))
                    .offset(x: 2, y: 2)
            }
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(sub.displayLabel).fontWeight(.medium).lineLimit(1)
                    if sub.isMuted {
                        Image(systemName: "bell.slash.fill")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
                Text(sub.hostLabel).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if unread > 0 {
                Text("\(unread)")
                    .font(.caption2).fontWeight(.semibold)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Brand.teal, in: Capsule())
            }
        }
        .padding(.vertical, 2)
        .contextMenu {
            Button(sub.isMuted ? "Unmute notifications" : "Mute notifications") {
                app.manager.setMuted(sub, !sub.isMuted)
            }
            Button("Edit subscription…") { onEdit(sub) }
            Button("Send test notification") { app.sendTest(sub) }
            Button("Clear messages") {
                app.manager.clearMessages(serverUrl: sub.serverUrl, topic: sub.topic)
            }
            Divider()
            Button("Unsubscribe", role: .destructive) { app.unsubscribe(sub) }
        }
    }

    private func avatarLetter(_ sub: Subscription) -> String {
        guard let first = sub.topic.first else { return "#" }
        return String(first).uppercased()
    }
}
