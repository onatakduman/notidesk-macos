import SwiftUI

/// The message list of the selected topic (or of every topic), grouped by day,
/// with a compose bar for quick replies to the topic.
struct TopicFeedView: View {
    @Environment(AppState.self) private var app

    var body: some View {
        VStack(spacing: 0) {
            let messages = app.currentMessages
            if messages.isEmpty {
                emptyState
            } else {
                feed(messages)
            }
            if app.selectedSubscription != nil {
                Divider()
                ComposeBar()
            }
        }
        .background(Color(NSColor.windowBackgroundColor))
    }

    private func feed(_ messages: [NtfyMessage]) -> some View {
        let days = Self.groupByDay(messages)
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10, pinnedViews: [.sectionHeaders]) {
                    ForEach(days, id: \.day) { group in
                        Section {
                            ForEach(group.messages) { message in
                                MessageRowView(message: message, showTopic: app.selectedSubscription == nil)
                                    .id(message.id)
                            }
                        } header: {
                            DayHeader(day: group.day)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
            }
            // Keep the newest message in view: at the top or the bottom,
            // depending on the "Message order" setting.
            .onChange(of: app.selection) { scrollToNewest(proxy, animated: false) }
            .onChange(of: app.settings.newestFirst) { scrollToNewest(proxy, animated: false) }
            .onChange(of: messages.last?.id) {
                if !app.settings.newestFirst { scrollToNewest(proxy, animated: true) }
            }
            .onAppear { scrollToNewest(proxy, animated: false) }
        }
    }

    private func scrollToNewest(_ proxy: ScrollViewProxy, animated: Bool) {
        let messages = app.currentMessages
        let newestFirst = app.settings.newestFirst
        guard let target = newestFirst ? messages.first : messages.last else { return }
        let anchor: UnitPoint = newestFirst ? .top : .bottom
        if animated {
            withAnimation { proxy.scrollTo(target.id, anchor: anchor) }
        } else {
            proxy.scrollTo(target.id, anchor: anchor)
        }
    }

    private static func groupByDay(_ messages: [NtfyMessage]) -> [(day: Date, messages: [NtfyMessage])] {
        let calendar = Calendar.current
        var groups: [(day: Date, messages: [NtfyMessage])] = []
        for message in messages {
            let day = calendar.startOfDay(for: message.timestamp)
            if groups.last?.day == day {
                groups[groups.count - 1].messages.append(message)
            } else {
                groups.append((day, [message]))
            }
        }
        return groups
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: app.isSearching ? "magnifyingglass"
                  : app.selectedSubscription == nil ? "tray" : "bell.badge")
                .font(.system(size: 48))
                .foregroundStyle(Brand.teal)
            if app.isSearching {
                Text("No results").font(.title3).fontWeight(.medium)
                Text("No messages match “\(app.searchText)”.").foregroundStyle(.secondary)
            } else if app.manager.subscriptions.isEmpty {
                Text("Subscribe to a topic to get started").font(.title3).fontWeight(.medium)
                Text("Notidesk shows messages published to your ntfy topics and notifies you as they arrive.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 380)
                Button("Subscribe to Topic…") { app.activeSheet = .subscribe }
                    .buttonStyle(.borderedProminent)
                    .tint(Brand.teal)
            } else if app.selectedSubscription == nil {
                Text("No notifications yet").font(.title3).fontWeight(.medium)
                Text("Messages from all your topics will appear here.").foregroundStyle(.secondary)
            } else {
                Text("No messages yet").font(.title3).fontWeight(.medium)
                Text("Messages published to this topic will appear here.").foregroundStyle(.secondary)
                exampleCommandBox
                Button("Publish a Notification…") { app.activeSheet = .publish }
                    .buttonStyle(.borderedProminent)
                    .tint(Brand.teal)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }

    private var exampleCommandBox: some View {
        VStack(spacing: 6) {
            Text("Or publish from a terminal:").font(.caption).foregroundStyle(.secondary)
            HStack {
                Text(exampleCommand)
                    .font(.system(.callout, design: .monospaced))
                    .textSelection(.enabled)
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(exampleCommand, forType: .string)
                } label: { Image(systemName: "doc.on.doc") }
                .buttonStyle(.borderless)
                .help("Copy command")
            }
            .padding(10)
            .background(Color(NSColor.controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
        }
    }

    private var exampleCommand: String {
        guard let sub = app.selectedSubscription, let url = app.topicURL(sub) else {
            return "curl -d \"Hello\" ntfy.sh/mytopic"
        }
        let target = url.absoluteString.replacingOccurrences(of: "https://", with: "")
        return "curl -d \"Backup successful 🎉\" \(target)"
    }
}

private struct DayHeader: View {
    let day: Date

    var body: some View {
        Text(label)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10).padding(.vertical, 3)
            .background(.regularMaterial, in: Capsule())
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
    }

    private var label: String {
        let calendar = Calendar.current
        if calendar.isDateInToday(day) { return String(localized: "Today") }
        if calendar.isDateInYesterday(day) { return String(localized: "Yesterday") }
        let sameYear = calendar.isDate(day, equalTo: Date(), toGranularity: .year)
        return day.formatted(sameYear ? .dateTime.weekday(.wide).month(.wide).day()
                                      : .dateTime.month(.wide).day().year())
    }
}

/// Quick publish to the selected topic.
struct ComposeBar: View {
    @Environment(AppState.self) private var app
    @State private var text = ""
    @State private var title = ""
    @State private var tags = ""
    @State private var priority = 3
    @State private var expanded = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if expanded {
                HStack(spacing: 8) {
                    TextField("Title", text: $title, prompt: Text("Title (optional)"))
                        .textFieldStyle(.roundedBorder)
                    TextField("Tags", text: $tags, prompt: Text("Tags, e.g. warning,backup"))
                        .textFieldStyle(.roundedBorder)
                    PriorityPicker(priority: $priority)
                        .labelsHidden()
                        .frame(width: 120)
                }
            }
            HStack(alignment: .bottom, spacing: 8) {
                Button {
                    withAnimation(.snappy) { expanded.toggle() }
                } label: {
                    Image(systemName: expanded ? "chevron.down.circle" : "slider.horizontal.3")
                }
                .buttonStyle(.borderless)
                .help(expanded ? "Hide options" : "Title, tags and priority")
                .padding(.bottom, 4)

                TextField("Message", text: $text, prompt: Text("Message to this topic…"), axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(1...5)
                    .onSubmit(send)

                Button(action: send) {
                    Image(systemName: "paperplane.fill")
                }
                .buttonStyle(.borderedProminent)
                .tint(Brand.teal)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .help("Publish (⌘↩)")
            }
            if let error {
                Text(error).font(.caption).foregroundStyle(.red)
            }
        }
        .padding(12)
        .background(Color(NSColor.windowBackgroundColor))
    }

    private func send() {
        guard let sub = app.selectedSubscription else { return }
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return }
        let titleValue = title.trimmingCharacters(in: .whitespaces)
        let tagsValue = tags.trimmingCharacters(in: .whitespaces)
        text = ""
        error = nil
        Task {
            let result = await app.manager.publish(PublishOptions(
                serverUrl: sub.serverUrl, topic: sub.topic, message: body,
                title: titleValue.isEmpty ? nil : titleValue, priority: priority,
                tags: tagsValue.isEmpty ? nil : tagsValue,
                authMode: sub.authMode, token: sub.token, username: sub.username, password: sub.password))
            if !result.success {
                error = String(localized: "Couldn't publish: \(result.error ?? String(localized: "unknown error"))")
                if text.isEmpty { text = body }
            }
        }
    }
}

/// ntfy's five priorities.
struct PriorityPicker: View {
    @Binding var priority: Int

    var body: some View {
        Picker("Priority", selection: $priority) {
            Text("Min").tag(1)
            Text("Low").tag(2)
            Text("Default").tag(3)
            Text("High").tag(4)
            Text("Urgent").tag(5)
        }
    }
}
