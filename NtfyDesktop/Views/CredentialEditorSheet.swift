import SwiftUI

/// Add or edit a saved server credential (Settings > Authentication).
struct CredentialEditorSheet: View {
    @Environment(AppState.self) private var app
    @Environment(\.dismiss) private var dismiss

    let editing: ServerCredential?

    @State private var server = "https://ntfy.sh"
    @State private var authIndex = 1   // 0=Token, 1=User/Pass
    @State private var token = ""
    @State private var username = ""
    @State private var password = ""
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(editing == nil ? "Add user" : "Edit user")
                .font(.title2).fontWeight(.semibold)
                .padding([.horizontal, .top], 20)

            Form {
                Section {
                    TextField("Server URL", text: $server)
                    Picker("Authentication", selection: $authIndex) {
                        Text("Access token").tag(0)
                        Text("Username & password").tag(1)
                    }
                    if authIndex == 0 {
                        SecureField("Access token (tk_…)", text: $token)
                    } else {
                        TextField("Username", text: $username)
                        SecureField("Password", text: $password)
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
                Button("Save") { save() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .tint(Brand.teal)
            }
            .padding(20)
        }
        .frame(width: 440)
        .onAppear {
            guard let c = editing else {
                server = app.settings.defaultServerUrl
                return
            }
            server = c.serverUrl
            authIndex = c.authMode == .token ? 0 : 1
            token = c.token; username = c.username; password = c.password
        }
    }

    private func save() {
        let serverTrimmed = server.trimmingCharacters(in: .whitespaces)
        guard serverTrimmed.hasPrefix("http://") || serverTrimmed.hasPrefix("https://") else {
            error = "Server URL must start with http:// or https://."
            return
        }
        let mode: AuthMode = authIndex == 0 ? .token : .usernamePassword
        if mode == .token && token.trimmingCharacters(in: .whitespaces).isEmpty {
            error = "Access token is required."; return
        }
        if mode == .usernamePassword && username.trimmingCharacters(in: .whitespaces).isEmpty {
            error = "Username is required."; return
        }

        app.updateSettings { settings in
            if let existing = editing, let idx = settings.credentials.firstIndex(where: { $0.id == existing.id }) {
                settings.credentials[idx].serverUrl = serverTrimmed
                settings.credentials[idx].authMode = mode
                settings.credentials[idx].token = token
                settings.credentials[idx].username = username
                settings.credentials[idx].password = password
            } else {
                settings.credentials.append(ServerCredential(
                    serverUrl: serverTrimmed, authMode: mode,
                    token: token, username: username, password: password))
            }
        }
        dismiss()
    }
}
