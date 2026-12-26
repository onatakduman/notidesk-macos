import SwiftUI
import UniformTypeIdentifiers

/// "Publish notification": the full ntfy publish feature set, with a "Publish
/// another" mode that keeps the sheet open after sending.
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
    @State private var priority = 3

    @State private var showMore = false
    @State private var clickUrl = ""
    @State private var iconUrl = ""
    @State private var attachUrl = ""
    @State private var attachFilename = ""
    @State private var localFile: URL?
    @State private var email = ""
    @State private var delay = ""
    @State private var actions = ""

    @State private var publishAnother = false
    @State private var status: String?
    @State private var statusIsError = false
    @State private var isBusy = false
    @State private var showFileImporter = false

    /// Subscribed topics, offered as quick destinations.
    private var destinations: [Subscription] { app.manager.subscriptions }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Publish Notification")
                .font(.title2).fontWeight(.semibold)
                .padding([.horizontal, .top], 20)

            Form {
                Section("Send to") {
                    if !destinations.isEmpty {
                        Picker("Topic", selection: destinationBinding) {
                            ForEach(destinations) { sub in
                                Text("\(sub.displayLabel) — \(sub.hostLabel)").tag(Optional(sub.id))
                            }
                            Divider()
                            Text("Other topic…").tag(String?.none)
                        }
                    }
                    if selectedDestination == nil {
                        TextField("Server URL", text: $serverUrl, prompt: Text("https://ntfy.sh"))
                        TextField("Topic name", text: $topic, prompt: Text("e.g. alerts"))
                    }
                }

                Section("Message") {
                    TextField("Title", text: $title, prompt: Text("Optional"))
                    TextField("Message", text: $messageText, prompt: Text("What happened?"), axis: .vertical)
                        .lineLimit(3...8)
                    TextField("Tags", text: $tags, prompt: Text("e.g. warning,backup"))
                    PriorityPicker(priority: $priority)
                    Toggle("Format as Markdown", isOn: $markdown)
                }

                Section {
                    Toggle("More options", isOn: $showMore.animation())
                } footer: {
                    if !showMore {
                        Text("Click link, icon, attachments, email, delayed delivery and action buttons.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }

                if showMore {
                    Section("Links") {
                        TextField("Click URL", text: $clickUrl, prompt: Text("Opened when the notification is clicked"))
                        TextField("Icon URL", text: $iconUrl, prompt: Text("PNG or JPEG"))
                    }
                    Section("Attachment") {
                        LabeledContent("File") {
                            HStack {
                                if let localFile {
                                    Label(localFile.lastPathComponent, systemImage: "paperclip")
                                        .lineLimit(1).truncationMode(.middle)
                                    Button("Remove") { self.localFile = nil }
                                        .controlSize(.small)
                                } else {
                                    Button("Choose File…") { showFileImporter = true }
                                        .controlSize(.small)
                                }
                            }
                        }
                        if localFile == nil {
                            TextField("Attachment URL", text: $attachUrl, prompt: Text("Or link a file by URL"))
                        }
                        TextField("File name", text: $attachFilename, prompt: Text("Optional"))
                    }
                    Section("Delivery") {
                        TextField("Delay", text: $delay, prompt: Text("e.g. 30m, 9am, tomorrow 10am"))
                        TextField("Also email to", text: $email, prompt: Text("name@example.com"))
                    }
                    Section {
                        TextField("Action buttons", text: $actions,
                                  prompt: Text("view, Open site, https://example.com"), axis: .vertical)
                            .lineLimit(1...3)
                    } header: {
                        Text("Action buttons")
                    } footer: {
                        Text("Up to three, separated by ; — see [ntfy's docs on action buttons](https://docs.ntfy.sh/publish/#action-buttons).")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }

                if let status {
                    Label(status, systemImage: statusIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(statusIsError ? .red : Brand.green)
                }
            }
            .formStyle(.grouped)

            HStack {
                Toggle("Publish another", isOn: $publishAnother)
                    .help("Keep this window open after publishing")
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button {
                    publish()
                } label: {
                    if isBusy { ProgressView().controlSize(.small) } else { Text("Publish") }
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .tint(Brand.teal)
                .disabled(isBusy)
            }
            .padding(20)
        }
        .frame(width: 540, height: showMore ? 720 : 560)
        .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [.item]) { result in
            if case .success(let url) = result {
                localFile = url
                if attachFilename.isEmpty { attachFilename = url.lastPathComponent }
            }
        }
    }

    // MARK: - Destination

    private var selectedDestination: Subscription? {
        destinations.first {
            $0.topic == topic && ServerCredential.sameServer($0.serverUrl, serverUrl)
        }
    }

    private var destinationBinding: Binding<String?> {
        Binding(
            get: { selectedDestination?.id },
            set: { id in
                if let id, let sub = destinations.first(where: { $0.id == id }) {
                    serverUrl = sub.serverUrl
                    topic = sub.topic
                } else {
                    topic = ""
                    serverUrl = app.settings.defaultServerUrl
                }
            })
    }

    // MARK: - Publishing

    private func publish() {
        status = nil
        let server = serverUrl.trimmingCharacters(in: .whitespaces)
        let topicTrimmed = topic.trimmingCharacters(in: .whitespaces)
        guard server.hasPrefix("http://") || server.hasPrefix("https://") else {
            fail("Enter a server URL that starts with https:// or http://."); return
        }
        guard !topicTrimmed.isEmpty else { fail("Choose or enter a topic."); return }

        // Read the chosen file now, while we still have sandbox access to it.
        var filePath: String?
        if let localFile {
            let access = localFile.startAccessingSecurityScopedResource()
            defer { if access { localFile.stopAccessingSecurityScopedResource() } }
            let copy = FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString)
                .appendingPathComponent(localFile.lastPathComponent)
            do {
                try FileManager.default.createDirectory(at: copy.deletingLastPathComponent(),
                                                        withIntermediateDirectories: true)
                try FileManager.default.copyItem(at: localFile, to: copy)
                filePath = copy.path
            } catch {
                fail("Couldn't read the file: \(error.localizedDescription)"); return
            }
        }

        let sub = selectedDestination
        let options = PublishOptions(
            serverUrl: server, topic: topicTrimmed, message: messageText,
            title: nilIfBlank(title), priority: priority, tags: nilIfBlank(tags),
            markdown: markdown, click: nilIfBlank(clickUrl),
            attachUrl: filePath == nil ? nilIfBlank(attachUrl) : nil,
            filename: nilIfBlank(attachFilename), localFilePath: filePath,
            email: nilIfBlank(email), delay: nilIfBlank(delay),
            icon: nilIfBlank(iconUrl), actions: nilIfBlank(actions),
            authMode: sub?.authMode ?? .none,
            token: sub?.token, username: sub?.username, password: sub?.password)

        isBusy = true
        Task {
            let (success, err) = await app.manager.publish(options)
            isBusy = false
            if let filePath { try? FileManager.default.removeItem(atPath: filePath) }
            if !success {
                fail("Couldn't publish: \(err ?? String(localized: "unknown error"))")
            } else if publishAnother {
                statusIsError = false
                status = String(localized: "Published to \(topicTrimmed).")
                messageText = ""; title = ""; localFile = nil; attachFilename = ""
            } else {
                dismiss()
            }
        }
    }

    private func fail(_ message: String.LocalizationValue) {
        statusIsError = true
        status = String(localized: message)
    }

    private func nilIfBlank(_ s: String) -> String? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }
}
