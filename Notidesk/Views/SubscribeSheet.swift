import SwiftUI

/// "Subscribe to topic", also used to edit a topic. The server picker offers
/// ntfy.sh, every saved account, or another server with its own sign-in.
struct SubscribeSheet: View {
    @Environment(AppState.self) private var app
    @Environment(\.dismiss) private var dismiss

    let editing: Subscription?

    @State private var topic = ""
    @State private var label = ""
    @State private var muted = false
    @State private var server: ServerChoice = .ntfySh
    @State private var serverUrl = ""
    @State private var authMode: AuthMode = .none
    @State private var token = ""
    @State private var username = ""
    @State private var password = ""
    @State private var error: String?
    @State private var symbol: String?
    @State private var colorHex: String?
    @State private var showSymbols = false

    enum ServerChoice: Hashable {
        case ntfySh
        case account(String)  // credential id
        case other
    }

    private var creds: [ServerCredential] { app.settings.credentials }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text(editing == nil ? "Subscribe to Topic" : "Edit Topic")
                    .font(.title2).fontWeight(.semibold)
                Text(editing == nil
                     ? "Get notified about messages published to a topic."
                     : "Change how this topic is shown and where it comes from.")
                    .foregroundStyle(.secondary)
            }
            .padding([.horizontal, .top], 20)

            Form {
                Section {
                    LabeledContent("Topic") {
                        HStack(spacing: 6) {
                            TextField("Topic", text: $topic, prompt: Text("e.g. backups"))
                                .labelsHidden()
                                .multilineTextAlignment(.trailing)
                            if editing == nil {
                                Button("Generate") { topic = Self.randomTopic() }
                                    .controlSize(.small)
                                    .help("Make up a name that's hard to guess")
                            }
                        }
                    }
                    TextField("Display name", text: $label, prompt: Text("Optional"))
                } footer: {
                    Text("On public servers anyone who knows a topic name can read it, so choose one that's hard to guess.")
                        .font(.caption).foregroundStyle(.secondary)
                }

                Section("Server") {
                    Picker("Server", selection: $server) {
                        Text("ntfy.sh").tag(ServerChoice.ntfySh)
                        ForEach(creds) { cred in
                            Text(cred.pickerLabel).tag(ServerChoice.account(cred.id))
                        }
                        Divider()
                        Text("Other server…").tag(ServerChoice.other)
                    }
                    if server == .other {
                        TextField("Server URL", text: $serverUrl, prompt: Text("https://ntfy.example.com"))
                        Picker("Sign-in", selection: $authMode) {
                            Text("None").tag(AuthMode.none)
                            Text("Access token").tag(AuthMode.token)
                            Text("Username and password").tag(AuthMode.usernamePassword)
                        }
                        if authMode == .token {
                            SecureField("Access token", text: $token, prompt: Text("tk_…"))
                        } else if authMode == .usernamePassword {
                            TextField("Username", text: $username, prompt: Text("Required"))
                            SecureField("Password", text: $password, prompt: Text("Required"))
                        }
                    }
                }

                appearanceSection

                Section {
                    Toggle("Mute notifications", isOn: $muted)
                } footer: {
                    Text("Muted topics still receive messages; they just don't show notifications.")
                        .font(.caption).foregroundStyle(.secondary)
                }

                if let error {
                    Text(error).foregroundStyle(.red)
                }
            }
            .formStyle(.grouped)
            .scrollDisabled(true)

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(editing == nil ? "Subscribe" : "Save") { submit() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .tint(Brand.teal)
                    .disabled(topic.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding([.horizontal, .bottom], 20)
        }
        .frame(width: 500)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear(perform: load)
    }

    private func load() {
        serverUrl = ""
        guard let sub = editing else {
            // Default to the configured server's saved account, if any.
            let defaultServer = app.settings.defaultServerUrl
            if let cred = creds.first(where: { ServerCredential.sameServer($0.serverUrl, defaultServer) }) {
                server = .account(cred.id)
            } else if ServerCredential.sameServer(defaultServer, "https://ntfy.sh") {
                server = .ntfySh
            } else {
                server = .other
                serverUrl = defaultServer
            }
            return
        }
        topic = sub.topic
        label = sub.label ?? ""
        muted = sub.isMuted
        symbol = sub.symbol
        colorHex = sub.colorHex
        if ServerCredential.sameServer(sub.serverUrl, "https://ntfy.sh") && sub.authMode == .none {
            server = .ntfySh
        } else if let cred = creds.first(where: {
            ServerCredential.sameServer($0.serverUrl, sub.serverUrl)
                && (sub.authMode == .none || ($0.authMode == sub.authMode && $0.token == sub.token
                                              && $0.username == sub.username))
        }) {
            server = .account(cred.id)
        } else {
            server = .other
            serverUrl = sub.serverUrl
            authMode = sub.authMode
            token = sub.token
            username = sub.username
            password = sub.password
        }
    }

    private func submit() {
        error = nil
        let topicTrimmed = topic.trimmingCharacters(in: .whitespaces)
        guard !topicTrimmed.isEmpty else { error = String(localized: "Enter a topic name."); return }
        guard topicTrimmed.range(of: #"^[-_A-Za-z0-9]{1,64}$"#, options: .regularExpression) != nil else {
            error = String(localized: "Topic names can use letters, numbers, - and _ (up to 64 characters).")
            return
        }

        var url = "https://ntfy.sh"
        var mode: AuthMode = .none
        var tok = "", user = "", pass = ""
        switch server {
        case .ntfySh:
            break
        case .account(let id):
            guard let cred = creds.first(where: { $0.id == id }) else { return }
            url = cred.serverUrl
            mode = cred.authMode; tok = cred.token; user = cred.username; pass = cred.password
        case .other:
            url = serverUrl.trimmingCharacters(in: .whitespaces)
            guard url.hasPrefix("http://") || url.hasPrefix("https://"), URL(string: url)?.host != nil else {
                error = String(localized: "Enter a server URL that starts with https:// or http://.")
                return
            }
            mode = authMode; tok = token; user = username; pass = password
            if mode == .token && tok.trimmingCharacters(in: .whitespaces).isEmpty {
                error = String(localized: "Enter the access token."); return
            }
            if mode == .usernamePassword && user.trimmingCharacters(in: .whitespaces).isEmpty {
                error = String(localized: "Enter the username."); return
            }
        }
        while url.hasSuffix("/") { url.removeLast() }

        let duplicate = app.manager.subscriptions.contains {
            $0.id != editing?.id && $0.topic == topicTrimmed && ServerCredential.sameServer($0.serverUrl, url)
        }
        guard !duplicate else { error = String(localized: "You're already subscribed to this topic."); return }

        let labelValue = label.trimmingCharacters(in: .whitespaces)
        if let existing = editing {
            var updated = existing
            updated.serverUrl = url; updated.topic = topicTrimmed
            updated.authMode = mode; updated.token = tok; updated.username = user; updated.password = pass
            updated.label = labelValue.isEmpty ? nil : labelValue
            updated.isMuted = muted
            updated.symbol = symbol
            updated.colorHex = colorHex
            app.manager.applyEdit(updated)
        } else {
            var sub = Subscription(serverUrl: url, topic: topicTrimmed,
                                   authMode: mode, token: tok, username: user, password: pass,
                                   isMuted: muted, label: labelValue.isEmpty ? nil : labelValue)
            sub.symbol = symbol
            sub.colorHex = colorHex
            app.manager.addSubscription(sub)
            app.select(.topic(sub.id))
        }
        dismiss()
    }

    // MARK: - Appearance

    private var previewLabel: String {
        let l = label.trimmingCharacters(in: .whitespaces)
        return l.isEmpty ? topic : l
    }

    private var previewColor: Color {
        if let colorHex { return Color(hex: colorHex) }
        return Brand.avatarColor(for: topic.trimmingCharacters(in: .whitespaces))
    }

    private var appearanceSection: some View {
        Section("Appearance") {
            LabeledContent("Icon") {
                HStack(spacing: 8) {
                    TopicAvatar(label: previewLabel, symbol: symbol, color: previewColor)
                    Button("Choose…") { showSymbols = true }
                        .popover(isPresented: $showSymbols, arrowEdge: .bottom) { symbolGrid }
                }
            }
            LabeledContent("Color") {
                HStack(spacing: 6) {
                    swatch(nil, Brand.avatarColor(for: topic.trimmingCharacters(in: .whitespaces)))
                        .help("Automatic")
                    ForEach(Brand.avatarPalette, id: \.self) { hex in
                        swatch(hex, Color(hex: hex))
                    }
                }
            }
        }
    }

    private func swatch(_ hex: String?, _ color: Color) -> some View {
        let selected = colorHex == hex
        return Button {
            colorHex = hex
        } label: {
            ZStack {
                Circle().fill(color).frame(width: 16, height: 16)
                if hex == nil {
                    Image(systemName: "wand.and.stars")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.white)
                }
            }
            .padding(2)
            .overlay(Circle().strokeBorder(selected ? Color.primary.opacity(0.7) : .clear, lineWidth: 1.5))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(hex == nil ? Text("Automatic color") : Text("Color \(hex!)"))
    }

    private var symbolGrid: some View {
        let columns = Array(repeating: GridItem(.fixed(34), spacing: 6), count: 6)
        return VStack(alignment: .leading, spacing: 10) {
            LazyVGrid(columns: columns, spacing: 6) {
                symbolButton(nil)
                ForEach(Brand.topicSymbols, id: \.self) { name in symbolButton(name) }
            }
        }
        .padding(12)
    }

    private func symbolButton(_ name: String?) -> some View {
        Button {
            symbol = name
            showSymbols = false
        } label: {
            TopicAvatar(label: previewLabel, symbol: name,
                        color: symbol == name ? previewColor : Color.secondary.opacity(0.35), size: 30)
        }
        .buttonStyle(.plain)
        .help(name == nil ? String(localized: "First letter") : name!)
        .accessibilityLabel(name.map { $0.split(separator: ".").joined(separator: " ") } ?? String(localized: "First letter"))
        .accessibilityAddTraits(symbol == name ? .isSelected : [])
    }

    static func randomTopic() -> String {
        let alphabet = Array("abcdefghijklmnopqrstuvwxyz0123456789")
        return String((0..<16).map { _ in alphabet.randomElement()! })
    }
}
