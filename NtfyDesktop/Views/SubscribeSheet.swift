import SwiftUI

/// "Subscribe to topic" (also used to edit an existing subscription). A single
/// Server/Account picker chooses ntfy.sh, a saved account, or a custom server.
struct SubscribeSheet: View {
    @Environment(AppState.self) private var app
    @Environment(\.dismiss) private var dismiss

    let editing: Subscription?

    @State private var topic = ""
    @State private var selectedAccount = 0
    @State private var serverUrl = "https://ntfy.sh"
    @State private var authIndex = 0   // 0=None, 1=Token, 2=User/Pass
    @State private var token = ""
    @State private var username = ""
    @State private var password = ""
    @State private var error: String?

    private var creds: [ServerCredential] { app.settings.credentials }
    private var otherIndex: Int { creds.count + 1 }
    private var isOther: Bool { selectedAccount == otherIndex }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(editing == nil ? "Subscribe to topic" : "Edit subscription")
                .font(.title2).fontWeight(.semibold)
                .padding([.horizontal, .top], 20)
                .padding(.bottom, 4)
            Text("Topics may not be password-protected, so choose a name that's not easy to guess.")
                .font(.callout).foregroundStyle(.secondary)
                .padding(.horizontal, 20)

            Form {
                Section {
                    HStack {
                        TextField("Topic name, e.g. alerts", text: $topic)
                        Button("Generate name") { topic = Self.randomTopic() }
                    }
                }
                Section("Server / account") {
                    Picker("Server", selection: $selectedAccount) {
                        Text("ntfy.sh").tag(0)
                        ForEach(Array(creds.enumerated()), id: \.offset) { idx, cred in
                            Text(cred.displayName).tag(idx + 1)
                        }
                        Text("Use another server…").tag(otherIndex)
                    }
                    if isOther {
                        TextField("Server URL", text: $serverUrl)
                        Picker("Authentication", selection: $authIndex) {
                            Text("None").tag(0)
                            Text("Access token").tag(1)
                            Text("Username & password").tag(2)
                        }
                        if authIndex == 1 {
                            SecureField("Access token (tk_…)", text: $token)
                        } else if authIndex == 2 {
                            TextField("Username", text: $username)
                            SecureField("Password", text: $password)
                        }
                    }
                }
                if let error {
                    Text(error).foregroundStyle(.red).font(.callout)
                }
            }
            .formStyle(.grouped)

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(editing == nil ? "Subscribe" : "Save") { submit() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .tint(Brand.teal)
            }
            .padding(20)
        }
        .frame(width: 460)
        .onAppear(perform: loadEditing)
    }

    private func loadEditing() {
        guard let sub = editing else {
            selectedAccount = creds.isEmpty ? 0 : 1
            serverUrl = app.settings.defaultServerUrl
            return
        }
        topic = sub.topic
        if ServerCredential.sameServer(sub.serverUrl, "https://ntfy.sh") && sub.authMode == .none {
            selectedAccount = 0
        } else if let idx = creds.firstIndex(where: { ServerCredential.sameServer($0.serverUrl, sub.serverUrl) }) {
            selectedAccount = idx + 1
        } else {
            selectedAccount = otherIndex
            serverUrl = sub.serverUrl
            authIndex = sub.authMode.rawValue
            token = sub.token
            username = sub.username
            password = sub.password
        }
    }

    private func submit() {
        let topicTrimmed = topic.trimmingCharacters(in: .whitespaces)
        var server = "https://ntfy.sh"
        var mode: AuthMode = .none
        var tok = "", user = "", pass = ""

        if selectedAccount == 0 {
            server = "https://ntfy.sh"
        } else if selectedAccount >= 1 && selectedAccount <= creds.count {
            let cred = creds[selectedAccount - 1]
            server = cred.serverUrl.trimmingCharacters(in: .whitespaces)
            mode = cred.authMode; tok = cred.token; user = cred.username; pass = cred.password
        } else {
            server = serverUrl.trimmingCharacters(in: .whitespaces)
            guard server.hasPrefix("http://") || server.hasPrefix("https://") else {
                error = "Server URL must start with http:// or https://."
                return
            }
            mode = AuthMode(rawValue: authIndex) ?? .none
            tok = token; user = username; pass = password
        }

        guard !topicTrimmed.isEmpty else { error = "Topic is required."; return }

        if let existing = editing {
            var updated = existing
            updated.serverUrl = server; updated.topic = topicTrimmed
            updated.authMode = mode; updated.token = tok; updated.username = user; updated.password = pass
            app.manager.applyEdit(updated)
        } else {
            app.manager.addSubscription(Subscription(
                serverUrl: server, topic: topicTrimmed,
                authMode: mode, token: tok, username: user, password: pass))
        }
        dismiss()
    }

    static func randomTopic() -> String {
        let alphabet = Array("abcdefghijklmnopqrstuvwxyz0123456789")
        return String((0..<12).map { _ in alphabet.randomElement()! })
    }
}
