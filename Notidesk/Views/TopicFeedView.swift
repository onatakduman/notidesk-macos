import SwiftUI

/// The message list of the selected topic (or of every topic), grouped by day,
/// with a compose bar for quick replies to the topic.
struct TopicFeedView: View {
    @Environment(AppState.self) private var app
    @State private var dropProblem: String?

    var body: some View {
        VStack(spacing: 0) {
            let messages = app.currentMessages
            if messages.isEmpty {
                emptyState
            } else {
                feed(messages)
            }
            if let sub = app.selectedSubscription {
                Divider()
                ComposeBar(sub: sub).id(sub.id)
            }
        }
        .background(Color(NSColor.windowBackgroundColor))
        .fileDrop { result in
            switch result {
            case .success(let file): app.present(.publish(file: file))
            case .failure(let error): dropProblem = error.localizedDescription
            }
        }
        .alert("Publish Notification", isPresented: Binding(get: { dropProblem != nil },
                                                            set: { if !$0 { dropProblem = nil } })) {
            Button("OK") {}
        } message: {
            Text(dropProblem ?? "")
        }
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
                .id(Self.feedId)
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
        if app.settings.newestFirst {
            // The whole feed, not its first message: the day's header would cover that one.
            proxy.scrollTo(Self.feedId, anchor: .top)
            return
        }
        guard let target = app.currentMessages.last else { return }
        if animated {
            withAnimation { proxy.scrollTo(target.id, anchor: .bottom) }
        } else {
            proxy.scrollTo(target.id, anchor: .bottom)
        }
    }

    private static let feedId = "feed"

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
                Button("Subscribe to Topic…") { app.present(.subscribe) }
                    .buttonStyle(.borderedProminent)
                    .tint(Brand.teal)
            } else if app.selectedSubscription == nil {
                Text("No notifications yet").font(.title3).fontWeight(.medium)
                Text("Messages from all your topics will appear here.").foregroundStyle(.secondary)
            } else {
                Text("No messages yet").font(.title3).fontWeight(.medium)
                Text("Messages published to this topic will appear here.").foregroundStyle(.secondary)
                exampleCommandBox
                Button("Publish a Notification…") { app.present(.publish(file: nil)) }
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
                } label: { Label("Copy command", systemImage: "doc.on.doc").labelStyle(.iconOnly) }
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
        // curl assumes http:// without a scheme, which only ntfy.sh is known to accept.
        let target = ServerCredential.sameServer(sub.serverUrl, "https://ntfy.sh")
            ? "ntfy.sh/\(sub.topic)" : url.absoluteString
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
    let sub: Subscription
    @State private var expanded = false
    @State private var choosingFile = false

    private var draft: Binding<Draft> {
        Binding(get: { app.drafts[sub.id] ?? Draft() }, set: { app.drafts[sub.id] = $0 })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if expanded {
                HStack(spacing: 8) {
                    TextField("Title", text: draft.title, prompt: Text("Title (optional)"))
                        .textFieldStyle(.roundedBorder)
                    TextField("Tags", text: draft.tags, prompt: Text("Tags, e.g. warning,backup"))
                        .textFieldStyle(.roundedBorder)
                    PriorityPicker(priority: draft.priority)
                        .labelsHidden()
                        .frame(width: 120)
                }
            }
            HStack(alignment: .bottom, spacing: 8) {
                Button {
                    withAnimation(.snappy) { expanded.toggle() }
                } label: {
                    Label(expanded ? "Hide options" : "Title, tags and priority",
                          systemImage: expanded ? "chevron.down.circle" : "slider.horizontal.3")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(.borderless)
                .help(expanded ? "Hide options" : "Title, tags and priority")
                .padding(.bottom, 4)

                Button { choosingFile = true } label: {
                    Label("Attach a file", systemImage: "paperclip").labelStyle(.iconOnly)
                }
                .buttonStyle(.borderless)
                .help("Attach a file")
                .padding(.bottom, 4)

                TextField("Message", text: draft.text, prompt: Text("Message to this topic…"), axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(1...5)
                    .onSubmit(send)

                Button(action: send) {
                    Label("Publish", systemImage: "paperplane.fill").labelStyle(.iconOnly)
                }
                .buttonStyle(.borderedProminent)
                .tint(Brand.teal)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(draft.wrappedValue.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .help("Publish (⌘↩)")
            }
            if let error = draft.wrappedValue.error {
                Text(error).font(.caption).foregroundStyle(.red)
            }
        }
        .padding(12)
        .background(Color(NSColor.windowBackgroundColor))
        .onAppear {
            // A draft with a title or priority shows them, or they would be sent unseen.
            let draft = draft.wrappedValue
            expanded = !draft.title.isEmpty || !draft.tags.isEmpty || draft.priority != 3
        }
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.data]) { result in
            if case .success(let file) = result { app.present(.publish(file: file)) }
        }
    }

    private func send() {
        let sent = draft.wrappedValue
        let body = sent.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return }
        let titleValue = sent.title.trimmingCharacters(in: .whitespaces)
        let tagsValue = sent.tags.trimmingCharacters(in: .whitespaces)
        // Also without the title and priority: the next message has its own.
        app.drafts[sub.id] = nil
        Task {
            let result = await app.manager.publish(PublishOptions(
                serverUrl: sub.serverUrl, topic: sub.topic, message: body,
                title: titleValue.isEmpty ? nil : titleValue, priority: sent.priority,
                tags: tagsValue.isEmpty ? nil : tagsValue,
                authMode: sub.authMode, token: sub.token, username: sub.username, password: sub.password))
            if !result.success {
                // Nothing typed meanwhile: give the message back.
                var failed = app.drafts[sub.id].flatMap { $0.text.isEmpty ? nil : $0 } ?? sent
                failed.error = String(localized: "Couldn't publish: \(result.error ?? String(localized: "unknown error"))")
                app.drafts[sub.id] = failed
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
            Text("Max").tag(5)
        }
    }
}
