import SwiftUI

/// "Connect an Agent": gives coding agents (Claude Code, Codex) or any script a
/// topic to publish to, with a ready-to-paste setup snippet.
struct AgentSheet: View {
    @Environment(AppState.self) private var app
    @Environment(\.dismiss) private var dismiss

    enum Agent: String, CaseIterable, Identifiable {
        case claudeCode, codex, other
        var id: String { rawValue }
    }

    /// A topic picked from the topic menu; nil lets the user choose one.
    let fixedTopic: Subscription?

    @State private var serverUrl: String
    @State private var topic: String
    @State private var agent: Agent = .claudeCode
    @State private var status: String?
    @State private var statusIsError = false
    /// When the first test was sent (unix time, a few seconds early).
    @State private var testSentAt: Int64?
    @State private var copied = false

    init(topic: Subscription?) {
        fixedTopic = topic
        _serverUrl = State(initialValue: topic?.serverUrl ?? "")
        _topic = State(initialValue: topic?.topic ?? "agent-" + SubscribeSheet.randomTopic().prefix(10))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Connect an Agent").font(.title2).fontWeight(.semibold)
                Text("Coding agents and scripts can notify you here when they finish or need you.")
                    .foregroundStyle(.secondary)
            }
            .padding([.horizontal, .top], 20)

            Form {
                Section("Topic") {
                    if let fixedTopic {
                        LabeledContent("Topic") {
                            Text(verbatim: "\(fixedTopic.displayLabel) · \(fixedTopic.hostLabel)")
                        }
                    } else {
                        Picker("Server", selection: $serverUrl) {
                            ForEach(servers, id: \.self) { Text(verbatim: hostLabel($0)).tag($0) }
                        }
                        LabeledContent("Topic") {
                            HStack(spacing: 6) {
                                TextField("Topic", text: $topic).labelsHidden()
                                    .multilineTextAlignment(.trailing)
                                Button("Generate") {
                                    topic = "agent-" + SubscribeSheet.randomTopic().prefix(10)
                                }
                                .controlSize(.small)
                            }
                        }
                    }
                }

                Section {
                    Picker("Agent", selection: $agent) {
                        Text(verbatim: "Claude Code").tag(Agent.claudeCode)
                        Text(verbatim: "Codex").tag(Agent.codex)
                        Text("Other").tag(Agent.other)
                    }
                    .pickerStyle(.segmented)
                    Text(instructions).font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    snippetBox
                } footer: {
                    if authHeader != nil {
                        Text("The setup includes your sign-in for this server. Keep it private.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }

                if let status {
                    Text(status).foregroundStyle(statusIsError ? .red : .secondary)
                }
            }
            .formStyle(.grouped)

            HStack {
                Button("Send Test") { sendTest() }
                    .disabled(!topicIsValid)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Done") {
                    if ensureSubscribed() != nil { dismiss() }
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .tint(Brand.teal)
                .disabled(!topicIsValid)
            }
            .padding([.horizontal, .bottom], 20)
        }
        .frame(width: 580, height: 640)
        .onAppear {
            if serverUrl.isEmpty { serverUrl = servers.first ?? "https://ntfy.sh" }
        }
    }

    // MARK: - Snippet

    private var snippetBox: some View {
        ZStack(alignment: .topTrailing) {
            ScrollView([.vertical, .horizontal]) {
                Text(verbatim: snippet)
                    .font(.system(.callout, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
            }
            .frame(height: agent == .claudeCode ? 230 : 110)
            .background(Color(NSColor.textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(snippet, forType: .string)
                copied = true
            } label: {
                Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
            }
            .controlSize(.small)
            .padding(6)
        }
        .onChange(of: agent) { copied = false }
        .onChange(of: topic) { copied = false }
    }

    private var instructions: LocalizedStringKey {
        switch agent {
        case .claudeCode:
            return "Add this to ~/.claude/settings.json. If the file already has a \"hooks\" section, add the Stop and Notification entries to it. You get a notification when Claude finishes or needs your input."
        case .codex:
            return "Add this line to ~/.codex/config.toml, above any [section]. You get a notification each time Codex finishes a turn."
        case .other:
            return "Run this at the end of a script or long command, for example: make build; curl …"
        }
    }

    private var topicURL: String {
        var base = targetServer
        while base.hasSuffix("/") { base.removeLast() }
        return "\(base)/\(trimmedTopic)"
    }

    private var authHeader: String? {
        app.manager.authorization(serverUrl: targetServer, topic: trimmedTopic)
    }

    private func curl(title: String?, priority: String? = nil, tags: String?, message: String) -> String {
        var parts = ["curl -s"]
        if let title { parts.append("-H \"Title: \(title)\"") }
        if let priority { parts.append("-H \"Priority: \(priority)\"") }
        if let tags { parts.append("-H \"Tags: \(tags)\"") }
        if let authHeader { parts.append("-H \"Authorization: \(authHeader)\"") }
        parts.append("-d \"\(message)\"")
        parts.append(topicURL)
        return parts.joined(separator: " ")
    }

    var snippet: String {
        let folder = "$(basename \"$PWD\")"
        switch agent {
        case .claudeCode:
            let stop = curl(title: "Claude Code", tags: "white_check_mark", message: "Finished in \(folder)")
            let needs = curl(title: "Claude Code", priority: "high", tags: "bell",
                             message: "Needs your input in \(folder)")
            let config: [String: Any] = ["hooks": [
                "Stop": [["hooks": [["type": "command", "command": stop]]]],
                "Notification": [["hooks": [["type": "command", "command": needs]]]],
            ]]
            let data = (try? JSONSerialization.data(
                withJSONObject: config, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])) ?? Data()
            return String(decoding: data, as: UTF8.self)
        case .codex:
            // Codex appends a JSON argument; running curl through sh -c ignores it.
            let cmd = curl(title: "Codex", tags: "robot", message: "Codex finished a turn in \(folder)")
            return "notify = [\"sh\", \"-c\", '\(cmd)', \"codex-notify\"]"
        case .other:
            return curl(title: nil, tags: "white_check_mark", message: "Done")
        }
    }

    // MARK: - Topic

    private var servers: [String] {
        var list: [String] = []
        func add(_ url: String) {
            var u = url.trimmingCharacters(in: .whitespaces)
            while u.hasSuffix("/") { u.removeLast() }
            guard MessageLinks.webURL(u) != nil, !list.contains(where: { ServerCredential.sameServer($0, u) }) else { return }
            list.append(u)
        }
        add(app.settings.defaultServerUrl)
        app.manager.subscriptions.forEach { add($0.serverUrl) }
        app.settings.credentials.forEach { add($0.serverUrl) }
        add("https://ntfy.sh")
        return list
    }

    private func hostLabel(_ url: String) -> String { URL(string: url)?.host ?? url }

    private var targetServer: String { fixedTopic?.serverUrl ?? serverUrl }

    private var trimmedTopic: String { topic.trimmingCharacters(in: .whitespaces) }

    private var topicIsValid: Bool {
        trimmedTopic.range(of: #"^[-_A-Za-z0-9]{1,64}$"#, options: .regularExpression) != nil
    }

    private var existingSubscription: Subscription? {
        app.manager.subscriptions.first {
            $0.topic == trimmedTopic && ServerCredential.sameServer($0.serverUrl, targetServer)
        }
    }

    /// The topic's subscription, created (and selected) if needed.
    @discardableResult
    private func ensureSubscribed() -> Subscription? {
        if let fixedTopic { return fixedTopic }
        guard topicIsValid else {
            status = String(localized: "Topic names can use letters, numbers, - and _ (up to 64 characters).")
            statusIsError = true
            return nil
        }
        if let existing = existingSubscription { return existing }
        var sub = Subscription(serverUrl: serverUrl, topic: trimmedTopic,
                               label: String(localized: "Agents"))
        sub.symbol = "terminal.fill"
        // `since=` also takes a unix time: fetch the test sent before subscribing.
        sub.lastMessageId = testSentAt.map(String.init)
        app.manager.addSubscription(sub)
        app.select(.topic(sub.id))
        return sub
    }

    /// Publishes a test message to the topic (subscribing happens on Done).
    private func sendTest() {
        let server = targetServer, topic = trimmedTopic
        if testSentAt == nil { testSentAt = Int64(Date().timeIntervalSince1970) - 5 }
        status = String(localized: "Sending a test…")
        statusIsError = false
        Task {
            let result = await app.manager.publishQuick(
                serverUrl: server, topic: topic,
                message: String(localized: "This is how your agent's notifications will look."),
                title: String(localized: "Agent test"), priority: 3, tags: "robot", own: false)
            statusIsError = !result.success
            if !result.success {
                status = String(localized: "Sending the test failed: \(result.error ?? String(localized: "unknown error"))")
            } else if existingSubscription != nil {
                status = String(localized: "Test sent. It should arrive in a moment.")
            } else {
                status = String(localized: "Test sent. Click Done to subscribe to the topic and see it here.")
            }
        }
    }
}
