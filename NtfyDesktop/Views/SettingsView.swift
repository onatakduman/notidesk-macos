import SwiftUI

struct SettingsView: View {
    @Environment(AppState.self) private var app
    @State private var editingCredential: ServerCredential?
    @State private var showCredentialEditor = false

    /// A binding over a single AppSettings field that persists on change.
    private func bind<T>(_ keyPath: WritableKeyPath<AppSettings, T>) -> Binding<T> {
        Binding(
            get: { app.settings[keyPath: keyPath] },
            set: { newValue in app.updateSettings { $0[keyPath: keyPath] = newValue } }
        )
    }

    var body: some View {
        ScrollViewReader { proxy in
            form
                #if DEBUG
                .task {
                    // Screenshot/testing aid: `-NotideskScrollToSupport YES`.
                    guard UserDefaults.standard.bool(forKey: "NotideskScrollToSupport") else { return }
                    try? await Task.sleep(for: .seconds(1.5))
                    proxy.scrollTo("support", anchor: .bottom)
                }
                #endif
        }
    }

    private var form: some View {
        Form {
            Section("General") {
                TextField("Default server URL", text: bind(\.defaultServerUrl))
                Picker("Appearance", selection: bind(\.theme)) {
                    Text("System").tag("Default")
                    Text("Light").tag("Light")
                    Text("Dark").tag("Dark")
                }
                Toggle("Keep running in the menu bar when window is closed",
                       isOn: bind(\.minimizeToTrayOnClose))
                Toggle("Launch at login", isOn: bind(\.launchAtLogin))
                Stepper(value: bind(\.maxHistory), in: 50...100_000, step: 50) {
                    Text("Keep up to \(app.settings.maxHistory) messages")
                }
            }

            Section("Notifications") {
                Toggle("Show notifications for incoming messages",
                       isOn: bind(\.notificationsEnabled))
                HStack {
                    Picker("Sound", selection: bind(\.notificationSound)) {
                        ForEach(NotificationService.sounds, id: \.key) { entry in
                            Text(entry.label).tag(entry.key)
                        }
                    }
                    Button {
                        app.notifications.previewSound(app.settings.notificationSound)
                    } label: { Image(systemName: "play.circle") }
                    .buttonStyle(.borderless)
                    .help("Preview sound")
                }
                Picker("Minimum priority", selection: minPriorityBinding) {
                    Text("Min").tag(1); Text("Low").tag(2); Text("Default").tag(3)
                    Text("High").tag(4); Text("Max").tag(5)
                }
            }

            Section("Subscribed topics") {
                if app.manager.subscriptions.isEmpty {
                    Text("No subscriptions yet.").foregroundStyle(.secondary)
                } else {
                    ForEach(app.manager.subscriptions) { sub in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(sub.displayLabel).fontWeight(.medium)
                                Text(sub.displayName).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Unsubscribe", role: .destructive) { app.unsubscribe(sub) }
                        }
                    }
                }
            }

            Section("Authentication") {
                if app.settings.credentials.isEmpty {
                    Text("No saved accounts. Add one to use as fallback auth for a server.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(app.settings.credentials) { cred in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(cred.displayName).fontWeight(.medium)
                                Text(cred.authMode == .token ? "Access token" : "Username & password")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Edit") {
                                editingCredential = cred
                                showCredentialEditor = true
                            }
                            Button("Remove", role: .destructive) {
                                app.updateSettings { $0.credentials.removeAll { $0.id == cred.id } }
                            }
                        }
                    }
                }
                Button {
                    editingCredential = nil
                    showCredentialEditor = true
                } label: { Label("Add user", systemImage: "plus") }
            }

            if app.supporter.isSupporter || app.supporter.isAvailable {
                SupporterSection(store: app.supporter).id("support")
            }

            Section {
                HStack {
                    Text("Notidesk").fontWeight(.medium)
                    Spacer()
                    Text("Version \(appVersion)").foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $showCredentialEditor) {
            CredentialEditorSheet(editing: editingCredential)
        }
    }

    private var appVersion: String {
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(short) (\(build))"
    }

    private var minPriorityBinding: Binding<Int> {
        Binding(
            get: { app.settings.minNotificationPriority },
            set: { newValue in app.updateSettings { $0.minNotificationPriority = newValue } }
        )
    }
}

/// "Support Notidesk": the optional one-time Supporter purchase. Nothing is locked
/// behind it; buyers see a thank-you badge instead of the offer.
private struct SupporterSection: View {
    let store: SupporterStore

    var body: some View {
        Section("Support Notidesk") {
            if store.isSupporter {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Notidesk Supporter").fontWeight(.medium)
                        Text("Thank you for supporting Notidesk!")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "heart.fill").foregroundStyle(.pink)
                }
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Every feature in Notidesk is free. If it's useful to you, "
                         + "a one-time purchase supports its development.")
                    Text("Supporters get a thank-you badge here. Nothing else changes.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                HStack {
                    Button {
                        Task { await store.purchase() }
                    } label: {
                        Label("Become a Supporter – \(store.product?.displayPrice ?? "")",
                              systemImage: "heart")
                    }
                    .disabled(store.isPurchasing || store.product == nil)
                    if store.isPurchasing { ProgressView().controlSize(.small) }
                    Spacer()
                    Button("Restore Purchases") {
                        Task { await store.restore() }
                    }
                    .buttonStyle(.link)
                }
            }
            if let message = store.errorMessage {
                Text(message).font(.caption).foregroundStyle(.red)
            }
        }
    }
}
