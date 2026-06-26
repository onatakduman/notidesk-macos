import SwiftUI
import UniformTypeIdentifiers

/// "Publish notification" — covers the full ntfy publish feature set and a
/// "Publish another" mode that keeps the sheet open after sending.
struct SendSheet: View {
    @Environment(AppState.self) private var app
    @Environment(\.dismiss) private var dismiss

    init(server: String, topic: String?) {
        _serverUrl = State(initialValue: server.isEmpty ? "https://ntfy.sh" : server)
        _topic = State(initialValue: topic ?? "")
    }

    @State private var serverUrl: String
    @State private var topic: String
    @State private var title = ""
    @State private var messageText = ""
    @State private var markdown = false
    @State private var tags = ""
    @State private var priorityIndex = 2

    @State private var showMore = false
    @State private var clickUrl = ""
    @State private var attachUrl = ""
    @State private var attachFilename = ""
    @State private var localFilePath = ""
    @State private var email = ""
    @State private var delay = ""

    @State private var publishAnother = false
    @State private var status: String?
    @State private var statusIsError = false
    @State private var isBusy = false
    @State private var showFileImporter = false

    private var localFileName: String {
        localFilePath.isEmpty ? "" : (localFilePath as NSString).lastPathComponent
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Publish notification")
                .font(.title2).fontWeight(.semibold)
                .padding([.horizontal, .top], 20)

            ScrollView {
                Form {
                    Section {
                        TextField("Server URL", text: $serverUrl)
                        TextField("Topic", text: $topic)
                    }
                    Section("Message") {
                        TextField("Title (optional)", text: $title)
                        TextField("Message", text: $messageText, axis: .vertical).lineLimit(3...8)
                        Toggle("Format as Markdown", isOn: $markdown)
                        TextField("Tags (comma-separated emoji shortcodes)", text: $tags)
                        Picker("Priority", selection: $priorityIndex) {
                            Text("Min").tag(0); Text("Low").tag(1); Text("Default").tag(2)
                            Text("High").tag(3); Text("Max").tag(4)
                        }
                    }
                    Section {
                        DisclosureGroup("Other features", isExpanded: $showMore) {
                            TextField("Click URL", text: $clickUrl)
                            TextField("Attachment URL", text: $attachUrl)
                            TextField("Attachment filename", text: $attachFilename)
                            HStack {
                                if localFileName.isEmpty {
                                    Text("No local file").foregroundStyle(.secondary)
                                } else {
                                    Label(localFileName, systemImage: "paperclip")
                                }
                                Spacer()
                                if !localFileName.isEmpty {
                                    Button("Remove") { localFilePath = "" }
                                }
                                Button("Choose file…") { showFileImporter = true }
                            }
                            TextField("Forward to email", text: $email)
                            TextField("Delay (e.g. 30min, tomorrow 10am)", text: $delay)
                        }
                    }
                    if let status {
                        Text(status)
                            .foregroundStyle(statusIsError ? .red : Brand.green)
                            .font(.callout)
                    }
                }
                .formStyle(.grouped)
            }

            HStack {
                Toggle("Publish another", isOn: $publishAnother)
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Publish") { publish() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .tint(Brand.teal)
                    .disabled(isBusy)
            }
            .padding(20)
        }
        .frame(width: 520, height: 620)
        .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [.item]) { result in
            if case .success(let url) = result {
                let didAccess = url.startAccessingSecurityScopedResource()
                localFilePath = url.path
                if attachFilename.isEmpty { attachFilename = url.lastPathComponent }
                if didAccess { url.stopAccessingSecurityScopedResource() }
            }
        }
    }

    private func publish() {
        status = nil
        let server = serverUrl.trimmingCharacters(in: .whitespaces)
        let topicTrimmed = topic.trimmingCharacters(in: .whitespaces)
        guard !server.isEmpty, !topicTrimmed.isEmpty else {
            statusIsError = true; status = "Server and topic are required."; return
        }

        let match = app.manager.subscriptions.first {
            ServerCredential.sameServer($0.serverUrl, server) && $0.topic == topicTrimmed
        }
        let options = PublishOptions(
            serverUrl: server, topic: topicTrimmed, message: messageText,
            title: nilIfBlank(title), priority: priorityIndex + 1, tags: nilIfBlank(tags),
            markdown: markdown, click: nilIfBlank(clickUrl), attachUrl: nilIfBlank(attachUrl),
            filename: nilIfBlank(attachFilename), localFilePath: nilIfBlank(localFilePath),
            email: nilIfBlank(email), delay: nilIfBlank(delay),
            authMode: match?.authMode ?? .none,
            token: match?.token, username: match?.username, password: match?.password)

        isBusy = true
        Task {
            let (success, err) = await app.manager.publish(options)
            isBusy = false
            if !success {
                statusIsError = true
                status = "Publish failed: \(err ?? "unknown error")"
            } else if publishAnother {
                statusIsError = false
                status = "Published to \(topicTrimmed)."
                messageText = ""; title = ""
            } else {
                dismiss()
            }
        }
    }

    private func nilIfBlank(_ s: String) -> String? {
        let t = s.trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? nil : t
    }
}
