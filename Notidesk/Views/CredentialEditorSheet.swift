import SwiftUI

/// Add or edit a saved server account (Settings › Accounts).
struct CredentialEditorSheet: View {
    enum Target: Identifiable {
        case add
        case edit(ServerCredential)
        var id: String {
            switch self {
            case .add: return "add"
            case .edit(let c): return c.id
            }
        }
    }

    @Environment(AppState.self) private var app
    @Environment(\.dismiss) private var dismiss

    private let editing: ServerCredential?

    @State private var server: String
    @State private var authMode: AuthMode
    @State private var token: String
    @State private var username: String
    @State private var password: String
    @State private var error: String?

    /// Fields are filled in the initializer, so they show their values on the
    /// very first frame (filling them in onAppear left them blank).
    init(target: Target) {
        switch target {
        case .add:
            editing = nil
            _server = State(initialValue: "")
            _authMode = State(initialValue: .usernamePassword)
            _token = State(initialValue: "")
            _username = State(initialValue: "")
            _password = State(initialValue: "")
        case .edit(let c):
            editing = c
            _server = State(initialValue: c.serverUrl)
            _authMode = State(initialValue: c.authMode == .token ? .token : .usernamePassword)
            _token = State(initialValue: c.token)
            _username = State(initialValue: c.username)
            _password = State(initialValue: c.password)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(editing == nil ? "Add Account" : "Edit Account")
                .font(.title2).fontWeight(.semibold)
                .padding([.horizontal, .top], 20)

            Form {
                Section {
                    TextField("Server", text: $server, prompt: Text(app.settings.defaultServerUrl))
                    Picker("Sign in with", selection: $authMode) {
                        Text("Username & password").tag(AuthMode.usernamePassword)
                        Text("Access token").tag(AuthMode.token)
                    }
                    .pickerStyle(.segmented)
                    if authMode == .token {
                        SecureField("Access token", text: $token, prompt: Text("tk_…"))
                    } else {
                        TextField("Username", text: $username, prompt: Text("Required"))
                        SecureField("Password", text: $password, prompt: Text("Required"))
                    }
                }
            }
            .formStyle(.grouped)

            // Not in the form: in the small Settings window it was below the visible part.
            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
            }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(editing == nil ? "Add" : "Save") { save() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .tint(Brand.teal)
            }
            .padding(20)
        }
        .frame(width: 460)
    }

    private func save() {
        var serverTrimmed = server.trimmingCharacters(in: .whitespaces)
        if serverTrimmed.isEmpty { serverTrimmed = app.settings.defaultServerUrl }
        if serverTrimmed.hasSuffix("/") { serverTrimmed.removeLast() }
        guard MessageLinks.webURL(serverTrimmed) != nil else {
            error = String(localized: "The server must start with https:// or http://.")
            return
        }
        if authMode == .token && token.trimmingCharacters(in: .whitespaces).isEmpty {
            error = String(localized: "Enter an access token."); return
        }
        if authMode == .usernamePassword && username.trimmingCharacters(in: .whitespaces).isEmpty {
            error = String(localized: "Enter a username."); return
        }
        let duplicate = app.settings.credentials.contains {
            $0.id != editing?.id && ServerCredential.sameServer($0.serverUrl, serverTrimmed)
        }
        if duplicate {
            error = String(localized: "There's already an account for this server."); return
        }

        // Keep only the fields of the chosen sign-in method.
        let tokenValue = authMode == .token ? token.trimmingCharacters(in: .whitespaces) : ""
        let userValue = authMode == .usernamePassword ? username.trimmingCharacters(in: .whitespaces) : ""
        let passValue = authMode == .usernamePassword ? password : ""

        let account = ServerCredential(
            id: editing?.id ?? UUID().uuidString, serverUrl: serverTrimmed, authMode: authMode,
            token: tokenValue, username: userValue, password: passValue)
        app.updateSettings { settings in
            if let idx = settings.credentials.firstIndex(where: { $0.id == account.id }) {
                settings.credentials[idx] = account
            } else {
                settings.credentials.append(account)
            }
        }
        app.manager.updateSignIn(from: editing ?? account, to: account)
        dismiss()
    }
}
