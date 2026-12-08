import AppKit
import Foundation
import Network
import Observation

/// Owns all subscription streaming connections and the shared message history.
/// Each active subscription runs a background task that streams the ntfy
/// newline-delimited JSON endpoint, reconnecting with exponential backoff on
/// failure. New messages are appended to `messages` (newest first) and surfaced
/// via `onMessage`.
@MainActor
@Observable
final class SubscriptionManager {
    /// Persisted subscriptions (also the binding source for the UI).
    private(set) var subscriptions: [Subscription] = []
    /// Message history, newest first.
    private(set) var messages: [NtfyMessage] = []
    /// Per-subscription runtime connection status (keyed by subscription id).
    private(set) var statuses: [String: ConnectionStatus] = [:]
    /// Per-subscription last error text (keyed by subscription id).
    private(set) var lastErrors: [String: String] = [:]

    /// Raised on the main actor for each new "message" event that this app did
    /// not publish itself (own messages are recorded in history only).
    @ObservationIgnored var onMessage: ((NtfyMessage) -> Void)?
    /// Supplies saved credentials for fallback auth resolution.
    @ObservationIgnored var credentialsProvider: () -> [ServerCredential] = { [] }

    @ObservationIgnored private let persistence: PersistenceService
    @ObservationIgnored private var streamTasks: [String: Task<Void, Never>] = [:]
    /// One token per running stream loop. A loop only reports status while its
    /// token is current, so a stopped loop can't overwrite a restarted one's state.
    @ObservationIgnored private var streamTokens: [String: UUID] = [:]
    @ObservationIgnored private var subscriptionsSaveTask: Task<Void, Never>?
    @ObservationIgnored private var wakeObserver: NSObjectProtocol?
    @ObservationIgnored private var pathMonitor: NWPathMonitor?
    @ObservationIgnored private var networkWasDown = false
    @ObservationIgnored private var seenMessageIds: Set<String> = []
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var maxHistory = 1000

    // Own-message filter. Messages this app publishes are recorded in history but
    // don't notify. The stream copy can arrive before or after the publish
    // response, so while a publish to a topic is in flight its incoming messages
    // are held until the response names the new message id (or a timeout passes).
    private static let ownMessageHoldSeconds: UInt64 = 10
    private static let maxRememberedOwnIds = 500
    @ObservationIgnored private var ownMessageIds: Set<String> = []
    @ObservationIgnored private var pendingPublishes: [String: Int] = [:]
    @ObservationIgnored private var heldMessages: [NtfyMessage] = []

    private let streamSession: URLSession = {
        let config = URLSessionConfiguration.default
        // ntfy sends a keepalive every ~45s. If nothing arrives for this long the
        // connection is dead (e.g. a silently dropped NAT mapping): fail and reconnect.
        config.timeoutIntervalForRequest = 100
        config.timeoutIntervalForResource = .infinity
        config.waitsForConnectivity = true
        return URLSession(configuration: config)
    }()
    private let publishSession: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30
        return URLSession(configuration: config)
    }()

    init(persistence: PersistenceService) {
        self.persistence = persistence
    }

    /// Loads persisted state and starts streaming all active subscriptions.
    func initialize(maxHistory: Int) {
        self.maxHistory = max(50, maxHistory)
        subscriptions = persistence.loadSubscriptions()
        messages = persistence.loadMessages()
        seenMessageIds = Set(messages.map(\.id).filter { !$0.isEmpty })
        startAll()
        observeSystemEvents()
    }

    /// Reconnects every stream after the Mac wakes from sleep or the network comes
    /// back, instead of waiting for the old (dead) connections to time out.
    private func observeSystemEvents() {
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.reconnectAll(reason: "wake") }
        }
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let up = path.status == .satisfied
            Task { @MainActor in self?.networkChanged(up: up) }
        }
        monitor.start(queue: DispatchQueue(label: "Notidesk.NetworkMonitor"))
        pathMonitor = monitor
    }

    private func networkChanged(up: Bool) {
        if !up {
            networkWasDown = true
        } else if networkWasDown {
            networkWasDown = false
            reconnectAll(reason: "network")
        }
    }

    /// Restarts all streams; each resumes from its last message.
    func reconnectAll(reason: String) {
        NSLog("Notidesk: reconnecting all streams (\(reason))")
        stopAll()
        startAll()
    }

    func updateMaxHistory(_ value: Int) {
        maxHistory = max(50, value)
        trimHistory()
    }

    func status(for sub: Subscription) -> ConnectionStatus { statuses[sub.id] ?? .disconnected }

    // MARK: - Subscription lifecycle

    func addSubscription(_ sub: Subscription) {
        subscriptions.append(sub)
        saveSubscriptions()
        start(sub)
    }

    func removeSubscription(_ sub: Subscription) {
        stop(sub)
        subscriptions.removeAll { $0.id == sub.id }
        statuses[sub.id] = nil
        lastErrors[sub.id] = nil
        saveSubscriptions()
    }

    /// Replaces a subscription's config and restarts its stream.
    func applyEdit(_ sub: Subscription) {
        // Only the name, look or mute changed: keep the stream running.
        if let idx = subscriptions.firstIndex(where: { $0.id == sub.id }),
           subscriptions[idx].sameConnection(as: sub) {
            var updated = sub
            updated.lastMessageId = subscriptions[idx].lastMessageId
            subscriptions[idx] = updated
            saveSubscriptions()
            return
        }
        stop(sub)
        var updated = sub
        if let idx = subscriptions.firstIndex(where: { $0.id == sub.id }) {
            // Same server and topic: keep the resume point the editor didn't see.
            let old = subscriptions[idx]
            if ServerCredential.sameServer(old.serverUrl, sub.serverUrl), old.topic == sub.topic {
                updated.lastMessageId = old.lastMessageId
            } else {
                updated.lastMessageId = nil
            }
            subscriptions[idx] = updated
        }
        saveSubscriptions()
        start(updated)
    }

    /// Toggles per-topic mute. Muted topics still stream and record history.
    func setMuted(_ sub: Subscription, _ muted: Bool) {
        guard let idx = subscriptions.firstIndex(where: { $0.id == sub.id }) else { return }
        subscriptions[idx].isMuted = muted
        saveSubscriptions()
    }

    /// Updates the display label override for a subscription.
    func setLabel(_ sub: Subscription, _ label: String?) {
        guard let idx = subscriptions.firstIndex(where: { $0.id == sub.id }) else { return }
        subscriptions[idx].label = label
        saveSubscriptions()
    }

    func saveSubscriptions() {
        let snapshot = subscriptions
        Task.detached { [persistence] in persistence.saveSubscriptions(snapshot) }
    }

    func startAll() { for sub in subscriptions { start(sub) } }

    func stopAll() {
        for task in streamTasks.values { task.cancel() }
        streamTasks.removeAll()
        streamTokens.removeAll()
    }

    private func start(_ sub: Subscription) {
        guard !sub.topic.isEmpty, streamTasks[sub.id] == nil else { return }
        let id = sub.id
        let token = UUID()
        streamTokens[id] = token
        streamTasks[id] = Task { [weak self] in
            await self?.streamLoop(subId: id, token: token)
        }
    }

    private func stop(_ sub: Subscription) {
        streamTasks[sub.id]?.cancel()
        streamTasks[sub.id] = nil
        streamTokens[sub.id] = nil
        statuses[sub.id] = .disconnected
        lastErrors[sub.id] = nil
    }

    // MARK: - Streaming

    private func streamLoop(subId: String, token: UUID) async {
        var attempt = 0
        func report(_ status: ConnectionStatus, _ error: String?) {
            guard streamTokens[subId] == token else { return }
            setStatus(subId, status, error)
        }

        while !Task.isCancelled {
            guard let sub = subscriptions.first(where: { $0.id == subId }) else { break }
            report(.connecting, nil)
            var opened = false
            do {
                try await streamOnce(sub: sub, sinceId: resumePoint(for: sub)) {
                    opened = true
                    report(.connected, nil)
                }
            } catch is CancellationError {
                break
            } catch let error as URLError where error.code == .cancelled {
                break
            } catch {
                NSLog("Notidesk: stream \(sub.displayName) failed: \(error.localizedDescription)")
                report(.error, error.localizedDescription)
            }

            if Task.isCancelled { break }

            // A connection that got as far as "open" was healthy: start backing off
            // from scratch. Repeated failures back off up to 60s.
            attempt = opened ? 1 : min(attempt + 1, 6)
            let delaySeconds = min(60, Int(pow(2.0, Double(attempt))))
            if !opened { report(.error, lastErrors[subId] ?? String(localized: "Reconnecting…")) }
            do {
                try await Task.sleep(nanoseconds: UInt64(delaySeconds) * 1_000_000_000)
            } catch {
                break
            }
        }
        report(.disconnected, nil)
    }

    /// Where a stream resumes: the persisted last message id, or for topics saved
    /// by older versions, the newest message in history for that topic.
    private func resumePoint(for sub: Subscription) -> String? {
        if let id = sub.lastMessageId, !id.isEmpty { return id }
        return messages.first {
            $0.topic == sub.topic && ServerCredential.sameServer($0.serverUrl, sub.serverUrl) && !$0.id.isEmpty
        }?.id
    }

    /// Remembers the newest message id for a subscription (saved debounced).
    private func recordResumePoint(_ subId: String, _ messageId: String) {
        guard !messageId.isEmpty, let idx = subscriptions.firstIndex(where: { $0.id == subId }),
              subscriptions[idx].lastMessageId != messageId else { return }
        subscriptions[idx].lastMessageId = messageId
        subscriptionsSaveTask?.cancel()
        subscriptionsSaveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            if Task.isCancelled { return }
            self?.saveSubscriptions()
        }
    }

    private func streamOnce(sub: Subscription, sinceId: String?, onOpen: () -> Void) async throws {
        let base = sub.serverUrl.hasSuffix("/") ? String(sub.serverUrl.dropLast()) : sub.serverUrl
        let encodedTopic = sub.topic.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? sub.topic
        var urlString = "\(base)/\(encodedTopic)/json"
        if let since = sinceId, let enc = since.addingPercentEncoding(withAllowedCharacters: .alphanumerics) {
            urlString += "?since=\(enc)"
        }
        guard let url = URL(string: urlString) else { throw URLError(.badURL) }

        var request = URLRequest(url: url)
        if let auth = sub.authorizationHeader() ?? resolveCredentialHeader(sub.serverUrl) {
            request.setValue(auth, forHTTPHeaderField: "Authorization")
        }

        let (bytes, response) = try await streamSession.bytes(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw NtfyError.http((response as? HTTPURLResponse)?.statusCode ?? -1)
        }

        for try await line in bytes.lines {
            if Task.isCancelled { break }
            if line.isEmpty { continue }
            guard let data = line.data(using: .utf8),
                  var msg = try? JSONDecoder().decode(NtfyMessage.self, from: data) else { continue }

            switch msg.event {
            case "open":
                onOpen()
            case "message":
                recordResumePoint(sub.id, msg.id)
                msg.serverUrl = sub.serverUrl
                handleMessage(msg)
            default:
                break  // keepalive, poll_request, etc.
            }
        }
    }

    private func handleMessage(_ msg: NtfyMessage) {
        if !msg.id.isEmpty {
            guard seenMessageIds.insert(msg.id).inserted else { return } // duplicate
        }
        if !msg.id.isEmpty, ownMessageIds.remove(msg.id) != nil {
            record(msg, notify: false)
        } else if pendingPublishes[publishKey(msg.serverUrl, msg.topic), default: 0] > 0 {
            heldMessages.append(msg)
            let id = msg.id
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: Self.ownMessageHoldSeconds * 1_000_000_000)
                self?.releaseHeld { $0.id == id }
            }
        } else {
            record(msg, notify: true)
        }
    }

    private func record(_ msg: NtfyMessage, notify: Bool) {
        messages.insert(msg, at: 0)
        trimHistory()
        if notify { onMessage?(msg) }
        debouncedSaveMessages()
    }

    /// Records held messages matching `predicate` as regular (notifying) messages.
    private func releaseHeld(where predicate: (NtfyMessage) -> Bool) {
        let release = heldMessages.filter(predicate)
        guard !release.isEmpty else { return }
        heldMessages.removeAll(where: predicate)
        for m in release { record(m, notify: true) }
    }

    private func publishKey(_ serverUrl: String, _ topic: String) -> String {
        var s = serverUrl.lowercased()
        while s.hasSuffix("/") { s.removeLast() }
        return s + "|" + topic
    }

    private func beginOwnPublish(_ key: String) {
        pendingPublishes[key, default: 0] += 1
    }

    /// Marks the published message as own (or remembers its id if the stream copy
    /// hasn't arrived yet), then releases other held messages once no publish to
    /// the topic is in flight.
    private func endOwnPublish(_ key: String, messageId: String?) {
        let remaining = max(0, pendingPublishes[key, default: 1] - 1)
        pendingPublishes[key] = remaining == 0 ? nil : remaining
        if let id = messageId, !id.isEmpty {
            if let idx = heldMessages.firstIndex(where: { $0.id == id }) {
                record(heldMessages.remove(at: idx), notify: false)
            } else if !seenMessageIds.contains(id) {
                if ownMessageIds.count >= Self.maxRememberedOwnIds { ownMessageIds.removeAll() }
                ownMessageIds.insert(id)
            }
        }
        if remaining == 0 {
            releaseHeld { self.publishKey($0.serverUrl, $0.topic) == key }
        }
    }

    private func trimHistory() {
        while messages.count > maxHistory {
            let removed = messages.removeLast()
            seenMessageIds.remove(removed.id)
        }
    }

    /// Removes only the messages belonging to a specific server+topic.
    func clearMessages(serverUrl: String, topic: String) {
        messages.removeAll { m in
            let match = m.topic == topic && ServerCredential.sameServer(m.serverUrl, serverUrl)
            if match { seenMessageIds.remove(m.id) }
            return match
        }
        debouncedSaveMessages()
    }

    func deleteMessage(_ message: NtfyMessage) {
        if let idx = messages.firstIndex(of: message) {
            seenMessageIds.remove(message.id)
            messages.remove(at: idx)
            debouncedSaveMessages()
        }
    }

    func clearHistory() {
        messages.removeAll()
        seenMessageIds.removeAll()
        debouncedSaveMessages()
    }

    /// Schedules a history write 1.5s after the last message; latest call wins.
    private func debouncedSaveMessages() {
        saveTask?.cancel()
        let snapshot = messages
        saveTask = Task { [persistence] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            if Task.isCancelled { return }
            await Task.detached { persistence.saveMessages(snapshot) }.value
        }
    }

    /// Persists the current message history immediately (e.g. on shutdown).
    func flushMessages() {
        persistence.saveMessages(messages)
    }

    private func setStatus(_ subId: String, _ status: ConnectionStatus, _ error: String?) {
        statuses[subId] = status
        lastErrors[subId] = error
    }

    // MARK: - Publishing

    /// Publishes a message with the full set of ntfy options. With a local file
    /// the request is a PUT (file as body); otherwise a POST with the message text.
    /// With `own` (the default) the published message is recorded without a
    /// notification; pass false for messages that should notify (test messages).
    func publish(_ o: PublishOptions, own: Bool = true) async -> (success: Bool, error: String?) {
        let base = o.serverUrl.hasSuffix("/") ? String(o.serverUrl.dropLast()) : o.serverUrl
        let encodedTopic = o.topic.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? o.topic
        guard let url = URL(string: "\(base)/\(encodedTopic)") else { return (false, String(localized: "Invalid server URL.")) }

        let uploadingFile: Bool
        var fileData: Data?
        if let path = o.localFilePath, !path.isEmpty, FileManager.default.fileExists(atPath: path) {
            fileData = try? Data(contentsOf: URL(fileURLWithPath: path))
            uploadingFile = fileData != nil
        } else {
            uploadingFile = false
        }

        var request = URLRequest(url: url)
        request.httpMethod = uploadingFile ? "PUT" : "POST"

        func header(_ name: String, _ value: String?) {
            if let value, !value.trimmingCharacters(in: .whitespaces).isEmpty {
                request.setValue(value, forHTTPHeaderField: name)
            }
        }

        if uploadingFile, let data = fileData {
            request.httpBody = data
            let fname = (o.filename?.isEmpty == false ? o.filename : (o.localFilePath as NSString?)?.lastPathComponent)
            header("Filename", fname)
            if !o.message.isEmpty { header("Message", o.message) }
        } else {
            request.httpBody = o.message.data(using: .utf8)
            if o.markdown {
                request.setValue("text/markdown", forHTTPHeaderField: "Content-Type")
            }
        }

        header("Title", o.title)
        if o.priority >= 1, o.priority <= 5, o.priority != 3 {
            request.setValue(String(o.priority), forHTTPHeaderField: "Priority")
        }
        header("Tags", o.tags)
        if o.markdown { request.setValue("yes", forHTTPHeaderField: "Markdown") }
        header("Click", o.click)
        header("Attach", o.attachUrl)
        if !uploadingFile { header("Filename", o.filename) }
        header("Email", o.email)
        header("Delay", o.delay)
        header("Icon", o.icon)
        header("Actions", o.actions)

        let auth = buildAuthorizationHeader(mode: o.authMode, token: o.token ?? "",
                                            username: o.username ?? "", password: o.password ?? "")
            ?? resolveCredentialHeader(o.serverUrl)
        if let auth { request.setValue(auth, forHTTPHeaderField: "Authorization") }

        let key = publishKey(o.serverUrl, o.topic)
        if own { beginOwnPublish(key) }
        var publishedId: String?
        defer { if own { endOwnPublish(key, messageId: publishedId) } }

        do {
            let (data, response) = try await publishSession.data(for: request)
            guard let http = response as? HTTPURLResponse else { return (false, String(localized: "No response.")) }
            if (200..<300).contains(http.statusCode) {
                publishedId = (try? JSONDecoder().decode(NtfyMessage.self, from: data))?.id
                return (true, nil)
            }
            let body = String(data: data, encoding: .utf8) ?? ""
            return (false, "HTTP \(http.statusCode): \(truncate(body, 200))")
        } catch {
            return (false, error.localizedDescription)
        }
    }

    /// Convenience publish that resolves auth from a matching subscription.
    func publishQuick(serverUrl: String, topic: String, message: String,
                      title: String? = nil, priority: Int = 3, tags: String? = nil,
                      own: Bool = true) async {
        let match = subscriptions.first {
            ServerCredential.sameServer($0.serverUrl, serverUrl) && $0.topic == topic
        }
        _ = await publish(PublishOptions(
            serverUrl: serverUrl, topic: topic, message: message,
            title: title, priority: priority, tags: tags,
            authMode: match?.authMode ?? .none,
            token: match?.token, username: match?.username, password: match?.password), own: own)
    }

    private func resolveCredentialHeader(_ serverUrl: String) -> String? {
        for c in credentialsProvider() where ServerCredential.sameServer(c.serverUrl, serverUrl) {
            if let header = c.authorizationHeader() { return header }
        }
        return nil
    }

    private func truncate(_ s: String, _ max: Int) -> String {
        s.count <= max ? s : String(s.prefix(max)) + "…"
    }
}

private enum NtfyError: LocalizedError {
    case http(Int)
    var errorDescription: String? {
        switch self {
        case .http(let code): return "HTTP \(code)"
        }
    }
}
