import SwiftUI
import UniformTypeIdentifiers

/// The app's Settings window (⌘,), laid out as standard macOS preference tabs.
struct SettingsView: View {
    enum Tab: String, Hashable { case general, notifications, accounts, about }

    @Environment(AppState.self) private var app
    @State private var tab: Tab = .general

    var body: some View {
        TabView(selection: $tab) {
            GeneralSettings()
                .tabItem { Label("General", systemImage: "gearshape") }
                .tag(Tab.general)
            NotificationSettings()
                .tabItem { Label("Notifications", systemImage: "bell.badge") }
                .tag(Tab.notifications)
            AccountSettings()
                .tabItem { Label("Accounts", systemImage: "person.crop.circle") }
                .tag(Tab.accounts)
            AboutSettings()
                .tabItem { Label("About", systemImage: "heart") }
                .tag(Tab.about)
        }
        .frame(width: 520)
        .frame(minHeight: 360)
        .task {
            await app.notifications.refreshPermission()
            #if DEBUG
            // Screenshot/testing aid: `-NotideskSettingsTab notifications`.
            if let raw = UserDefaults.standard.string(forKey: "NotideskSettingsTab"),
               let t = Tab(rawValue: raw) { tab = t }
            #endif
        }
    }
}

/// A binding over a single AppSettings field that persists on change.
@MainActor
private func settingBinding<T>(_ app: AppState, _ keyPath: WritableKeyPath<AppSettings, T>) -> Binding<T> {
    Binding(
        get: { app.settings[keyPath: keyPath] },
        set: { newValue in app.updateSettings { $0[keyPath: keyPath] = newValue } }
    )
}

// MARK: - General

private struct GeneralSettings: View {
    @Environment(AppState.self) private var app

    var body: some View {
        Form {
            Section {
                LoginItemToggle(item: app.loginItem)
                Toggle("Keep running in the menu bar when the window closes",
                       isOn: settingBinding(app, \.minimizeToTrayOnClose))
                Picker("Appearance", selection: settingBinding(app, \.theme)) {
                    Text("System").tag("Default")
                    Text("Light").tag("Light")
                    Text("Dark").tag("Dark")
                }
                LanguagePicker()
            }
            Section {
                DefaultServerField()
                Picker("Message order", selection: settingBinding(app, \.newestFirst)) {
                    Text("Newest on top").tag(true)
                    Text("Oldest on top").tag(false)
                }
                Picker("Message history", selection: settingBinding(app, \.maxHistory)) {
                    ForEach([100, 500, 1000, 5000, 10_000], id: \.self) { n in
                        Text("Keep \(n.formatted()) messages").tag(n)
                    }
                    if ![100, 500, 1000, 5000, 10_000].contains(app.settings.maxHistory) {
                        Text("Keep \(app.settings.maxHistory.formatted()) messages")
                            .tag(app.settings.maxHistory)
                    }
                }
            } footer: {
                Text("The default server is pre-filled when you subscribe or publish.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

/// The default server. Saved only while it is a usable address, not after every key.
private struct DefaultServerField: View {
    @Environment(AppState.self) private var app
    @State private var text: String?

    private var typed: String { text ?? app.settings.defaultServerUrl }
    private var isValid: Bool {
        typed.trimmingCharacters(in: .whitespaces).isEmpty || MessageLinks.webURL(typed) != nil
    }

    var body: some View {
        TextField("Default server", text: Binding(get: { typed }, set: { value in
            text = value
            guard isValid else { return }
            let server = value.trimmingCharacters(in: .whitespaces)
            app.updateSettings { $0.defaultServerUrl = server.isEmpty ? "https://ntfy.sh" : server }
        }), prompt: Text("https://ntfy.sh"))
        if !isValid {
            Text("Not saved: enter an address that starts with https:// or http://.")
                .font(.caption).foregroundStyle(.red)
        }
    }
}

/// "Open at login", showing what macOS reports rather than a saved wish.
private struct LoginItemToggle: View {
    let item: LoginItemService

    var body: some View {
        Toggle("Open at login", isOn: Binding(get: { item.isEnabled }, set: { item.setEnabled($0) }))
            .onAppear { item.refresh() }
        if item.requiresApproval {
            HStack(alignment: .top) {
                Text("Turned off in macOS. Allow Notidesk under System Settings › General › Login Items.")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Open System Settings") { item.openSystemSettings() }
            }
        }
        if let error = item.errorMessage {
            Text("Couldn't change this setting: \(error)").font(.caption).foregroundStyle(.red)
        }
    }
}

// MARK: - Notifications

private struct NotificationSettings: View {
    @Environment(AppState.self) private var app
    @State private var importing = false
    @State private var importError: String?

    var body: some View {
        Form {
            Section {
                PermissionRow(notifications: app.notifications)
            }
            Section {
                Toggle("Show notifications for incoming messages",
                       isOn: settingBinding(app, \.notificationsEnabled))
                Picker("Only notify for", selection: settingBinding(app, \.minNotificationPriority)) {
                    Text("All messages").tag(1)
                    Text("Low priority and above").tag(2)
                    Text("Default priority and above").tag(3)
                    Text("High priority and above").tag(4)
                    Text("Max only").tag(5)
                }
                .disabled(!app.settings.notificationsEnabled)
                HStack {
                    Picker("Sound", selection: settingBinding(app, \.notificationSound)) {
                        soundOptions
                    }
                    Button {
                        app.notifications.previewSound(app.settings.notificationSound)
                    } label: { Label("Play sound", systemImage: "play.circle").labelStyle(.iconOnly) }
                    .buttonStyle(.borderless)
                    .help("Play sound")
                }
                .disabled(!app.settings.notificationsEnabled)
                HStack {
                    Picker("High priority sound", selection: settingBinding(app, \.highPrioritySound)) {
                        Text("Same as above").tag("")
                        Divider()
                        soundOptions
                    }
                    Button {
                        app.notifications.previewSound(app.settings.soundKey(forPriority: 4))
                    } label: { Label("Play sound", systemImage: "play.circle").labelStyle(.iconOnly) }
                    .buttonStyle(.borderless)
                    .help("Play sound")
                }
                .disabled(!app.settings.notificationsEnabled)
            } footer: {
                Text("Low and minimum priority messages arrive quietly, without a sound. While a Focus is on, macOS holds back all messages, urgent ones included, unless you allow Notidesk in System Settings › Focus.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                ForEach(app.settings.customSounds) { sound in
                    HStack {
                        Label(sound.name, systemImage: "waveform")
                        Spacer()
                        Button {
                            app.notifications.previewSound(sound.key)
                        } label: { Label("Play sound", systemImage: "play.circle").labelStyle(.iconOnly) }
                        .buttonStyle(.borderless)
                        .help("Play sound")
                        Button {
                            app.removeCustomSound(sound)
                        } label: { Label("Remove sound", systemImage: "trash").labelStyle(.iconOnly) }
                        .buttonStyle(.borderless)
                        .help("Remove sound")
                    }
                }
                HStack {
                    Button("Add Sound…") { importing = true }
                    Spacer()
                }
                if let importError {
                    Text(importError).font(.caption).foregroundStyle(.red)
                }
            } header: {
                Text("Custom sounds")
            } footer: {
                Text("Any audio file up to 30 seconds. Added sounds appear in the sound menus above.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                HStack {
                    Button("Send Test Notification") {
                        app.notifications.sendTest(soundKey: app.settings.notificationSound)
                    }
                    Spacer()
                    Button("Notification Settings…") { app.notifications.openSystemSettings() }
                }
            }
        }
        .formStyle(.grouped)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.audio]) { result in
            importError = nil
            do {
                try app.addCustomSound(from: try result.get())
            } catch {
                importError = error.localizedDescription
            }
        }
    }

    @ViewBuilder private var soundOptions: some View {
        ForEach(NotificationService.sounds, id: \.key) { entry in
            Text(entry.label).tag(entry.key)
        }
        if !app.settings.customSounds.isEmpty {
            Divider()
            ForEach(app.settings.customSounds) { sound in
                Text(sound.name).tag(sound.key)
            }
        }
    }
}

/// Shows whether macOS lets Notidesk display notifications, with a fix-it button.
private struct PermissionRow: View {
    let notifications: NotificationService

    var body: some View {
        switch notifications.permission {
        case .authorized where notifications.alertsVisible:
            Label("Notifications are on", systemImage: "checkmark.circle.fill")
                .foregroundStyle(Brand.green)
        case .authorized:
            warning("Notifications are delivered silently",
                    detail: "The alert style is set to None in System Settings, so banners don't appear.")
        case .denied:
            warning("Notifications are turned off for Notidesk",
                    detail: "Turn on “Allow notifications” in System Settings to see incoming messages.")
        case .notDetermined:
            HStack {
                Label("Notidesk hasn't asked to show notifications yet", systemImage: "bell")
                Spacer()
                Button("Allow…") { Task { await notifications.requestIfNeeded() } }
            }
        case .unknown:
            Label("Checking notification permission…", systemImage: "bell")
                .foregroundStyle(.secondary)
        }
    }

    private func warning(_ title: LocalizedStringKey, detail: LocalizedStringKey) -> some View {
        HStack(alignment: .top) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(.medium)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Open System Settings") { notifications.openSystemSettings() }
        }
    }
}

// MARK: - Accounts

private struct AccountSettings: View {
    @Environment(AppState.self) private var app
    /// Drives the editor sheet. `.sheet(item:)` hands the sheet the value it was
    /// opened with, so the fields are filled in when editing.
    @State private var editor: CredentialEditorSheet.Target?
    @State private var removing: ServerCredential?

    var body: some View {
        Form {
            Section {
                if app.settings.credentials.isEmpty {
                    Text("No accounts yet.").foregroundStyle(.secondary)
                } else {
                    ForEach(app.settings.credentials) { cred in
                        HStack {
                            Image(systemName: cred.authMode == .token ? "key.fill" : "person.fill")
                                .foregroundStyle(.secondary)
                                .frame(width: 20)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(cred.hostLabel).fontWeight(.medium)
                                Text(cred.authSummary).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Edit…") { editor = .edit(cred) }
                            Button(role: .destructive) { removing = cred } label: {
                                Label("Remove account", systemImage: "trash").labelStyle(.iconOnly)
                            }
                            .buttonStyle(.borderless)
                            .help("Remove account")
                        }
                        .contextMenu {
                            Button("Edit…") { editor = .edit(cred) }
                            Button("Remove…", role: .destructive) { removing = cred }
                        }
                    }
                }
            } header: {
                Text("Accounts")
            } footer: {
                Text("Sign in to servers that need it. Topics on that server use this account unless the topic has its own sign-in.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Button { editor = .add } label: { Label("Add Account…", systemImage: "plus") }
            }
        }
        .formStyle(.grouped)
        .sheet(item: $editor) { target in
            CredentialEditorSheet(target: target)
        }
        .confirmationDialog(
            "Remove the account for \(removing?.hostLabel ?? "")?",
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            presenting: removing
        ) { cred in
            Button("Remove", role: .destructive) {
                app.updateSettings { $0.credentials.removeAll { $0.id == cred.id } }
            }
        } message: { _ in
            Text("Topics on this server without their own sign-in can't sign in any more.")
        }
    }
}

// MARK: - About

private struct AboutSettings: View {
    @Environment(AppState.self) private var app

    var body: some View {
        Form {
            Section {
                HStack(spacing: 12) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable().frame(width: 48, height: 48)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Notidesk").font(.title3).fontWeight(.semibold)
                        Text("Version \(Log.appVersion)").foregroundStyle(.secondary)
                        Text("A desktop client for ntfy.").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Link("ntfy documentation", destination: AppLinks.ntfyDocs)
                Link("Privacy Policy", destination: AppLinks.privacyPolicy)
            }
            if app.supporter.isOffered {
                SupporterSection(store: app.supporter)
            }
            DiagnosticsSection()
        }
        .formStyle(.grouped)
        .task { await app.supporter.loadIfNeeded() }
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
                    Text("Every feature in Notidesk is free. If it's useful to you, a one-time purchase supports its development.")
                    Text("Supporters get a thank-you badge here. Nothing else changes.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                HStack {
                    if let product = store.product {
                        Button {
                            Task { await store.purchase() }
                        } label: {
                            Label("Become a Supporter – \(product.displayPrice)", systemImage: "heart")
                        }
                        .disabled(store.isPurchasing)
                    } else if store.lookupFailed {
                        Text("Couldn't reach the App Store.").foregroundStyle(.secondary)
                        Button("Try Again") { Task { await store.load() } }
                    } else {
                        ProgressView().controlSize(.small)
                    }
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
            if let notice = store.notice {
                Text(notice).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

/// The local log of errors and crashes, for problem reports. Nothing is sent.
private struct DiagnosticsSection: View {
    @State private var copied = false

    var body: some View {
        Section("Diagnostics") {
            Text("Notidesk keeps a log of errors and crashes on this Mac. It is never sent anywhere; copy it when you report a problem. It has no messages or passwords, but can contain server names.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Report a Problem…") { AppLinks.reportProblem() }
                Button(copied ? "Copied" : "Copy Diagnostics") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(Log.report(), forType: .string)
                    copied = true
                }
                Button("Show Log in Finder") {
                    if let file = Log.currentFile { NSWorkspace.shared.activateFileViewerSelecting([file]) }
                }
            }
        }
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(2))
            copied = false
        }
    }
}

/// App language: follow macOS, or force English or Turkish. macOS reads the
/// choice at launch, so a change offers to restart Notidesk.
private struct LanguagePicker: View {
    @State private var choice = AppLanguage.current
    @State private var launched = AppLanguage.current

    var body: some View {
        Picker("Language", selection: $choice) {
            Text("System").tag(AppLanguage.system)
            Text(verbatim: "English").tag(AppLanguage.english)
            Text(verbatim: "Türkçe").tag(AppLanguage.turkish)
        }
        .onChange(of: choice) { AppLanguage.current = choice }
        if choice != launched {
            HStack {
                Text("Restart Notidesk to use the new language.")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Restart Now") { AppLanguage.relaunch() }
            }
        }
    }
}

enum AppLanguage: String {
    case system, english = "en", turkish = "tr"

    static var current: AppLanguage {
        get {
            let langs = UserDefaults.standard.persistentDomain(
                forName: Bundle.main.bundleIdentifier ?? "")?["AppleLanguages"] as? [String]
            guard let first = langs?.first else { return .system }
            return first.hasPrefix("tr") ? .turkish : .english
        }
        set {
            if newValue == .system {
                UserDefaults.standard.removeObject(forKey: "AppleLanguages")
            } else {
                UserDefaults.standard.set([newValue.rawValue], forKey: "AppleLanguages")
            }
        }
    }

    @MainActor
    static func relaunch() {
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: config) { _, error in
            if let error {
                Log.error("Restarting failed", error) // stay open: nothing would replace this copy
                return
            }
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }
}
