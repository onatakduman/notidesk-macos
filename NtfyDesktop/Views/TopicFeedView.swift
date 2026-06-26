import SwiftUI

struct TopicFeedView: View {
    @Environment(AppState.self) private var app
    let onPublish: () -> Void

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
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 10) {
                    ForEach(messages) { message in
                        MessageRowView(message: message, showTopic: app.selectedSubscription == nil)
                            .id(message.id)
                    }
                }
                .padding(16)
            }
            .onChange(of: messages.count) {
                if let last = messages.last {
                    withAnimation { proxy.scrollTo(last.id, anchor: .bottom) }
                }
            }
            .onAppear {
                if let last = messages.last { proxy.scrollTo(last.id, anchor: .bottom) }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "bell.badge")
                .font(.system(size: 52))
                .foregroundStyle(Brand.teal)
            Text(app.selectedSubscription == nil ? "No notifications yet" : "You're subscribed to this topic")
                .font(.title3).fontWeight(.medium)
            Text("Messages published to this topic will appear here.")
                .foregroundStyle(.secondary)
            if app.selectedSubscription != nil {
                VStack(spacing: 6) {
                    Text("Try publishing from your terminal:")
                        .font(.caption).foregroundStyle(.secondary)
                    HStack {
                        Text(exampleCommand)
                            .font(.system(.callout, design: .monospaced))
                            .textSelection(.enabled)
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(exampleCommand, forType: .string)
                        } label: { Image(systemName: "doc.on.doc") }
                        .buttonStyle(.borderless)
                    }
                    .padding(10)
                    .background(Color(NSColor.controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                }
                Button("Publish a notification", action: onPublish)
                    .buttonStyle(.borderedProminent)
                    .tint(Brand.teal)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }

    private var exampleCommand: String {
        guard let sub = app.selectedSubscription else {
            return "curl -d \"Hello world\" ntfy.sh/mytopic"
        }
        let host = URL(string: sub.serverUrl)?.host ?? sub.serverUrl
        return "curl -d \"Backup successful 🎉\" \(host)/\(sub.topic)"
    }
}

struct ComposeBar: View {
    @Environment(AppState.self) private var app
    @State private var text = ""
    @State private var title = ""
    @State private var tags = ""
    @State private var priorityIndex = 2
    @State private var expanded = false

    var body: some View {
        VStack(spacing: 8) {
            if expanded {
                HStack(spacing: 8) {
                    TextField("Title (optional)", text: $title).textFieldStyle(.roundedBorder)
                    TextField("Tags, comma-separated", text: $tags).textFieldStyle(.roundedBorder)
                    Picker("Priority", selection: $priorityIndex) {
                        Text("Min").tag(0); Text("Low").tag(1); Text("Default").tag(2)
                        Text("High").tag(3); Text("Max").tag(4)
                    }
                    .pickerStyle(.menu).labelsHidden().frame(width: 110)
                }
            }
            HStack(spacing: 8) {
                Button {
                    withAnimation { expanded.toggle() }
                } label: {
                    Image(systemName: expanded ? "chevron.down" : "slider.horizontal.3")
                }
                .buttonStyle(.borderless)
                .help("More options")

                TextField("Type a message…", text: $text, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(1...4)
                    .onSubmit(send)

                Button(action: send) {
                    Image(systemName: "paperplane.fill")
                }
                .buttonStyle(.borderedProminent)
                .tint(Brand.teal)
                .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(12)
        .background(Color(NSColor.windowBackgroundColor))
    }

    private func send() {
        guard let sub = app.selectedSubscription else { return }
        let body = text.trimmingCharacters(in: .whitespaces)
        guard !body.isEmpty else { return }
        let titleValue = title.trimmingCharacters(in: .whitespaces)
        let tagsValue = tags.trimmingCharacters(in: .whitespaces)
        text = ""
        Task {
            await app.manager.publishQuick(
                serverUrl: sub.serverUrl, topic: sub.topic, message: body,
                title: titleValue.isEmpty ? nil : titleValue,
                priority: priorityIndex + 1,
                tags: tagsValue.isEmpty ? nil : tagsValue)
        }
    }
}
