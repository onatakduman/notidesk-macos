import AppKit
import Foundation
import Network
import Observation

/// Owns all subscription streaming connections and the shared message history.
/// Each active subscription runs a background task that streams the ntfy
/// newline-delimited JSON endpoint, reconnecting with exponential backoff on
/// failure. New messages are added to `messages` (newest first) and surfaced
/// via `onMessages`.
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

    /// Raised on the main actor with new messages, oldest first, that this app did
    /// not publish itself (own messages are recorded in history only).
    @ObservationIgnored var onMessages: (([NtfyMessage]) -> Void)?
    /// Raised after the user deleted messages (not when old ones are trimmed).
    @ObservationIgnored var onDeleted: (([NtfyMessage]) -> Void)?
    /// Supplies saved credentials for fallback auth resolution.
    @ObservationIgnored var credentialsProvider: () -> [ServerCredential] = { [] }

    @ObservationIgnored private let persistence: PersistenceService
    @ObservationIgnored private var streamTasks: [String: Task<Void, Never>] = [:]
    /// One token per running stream loop. A loop only reports status while its
    /// token is current, so a stopped loop can't overwrite a restarted one's state.
    @ObservationIgnored private var streamTokens: [String: UUID] = [:]
    /// Stream loops whose current connection got as far as "open", with the server's time then.
    @ObservationIgnored private var openedStreams: [UUID: Int64] = [:]
    @ObservationIgnored private var wakeObserver: NSObjectProtocol?
    @ObservationIgnored private var pathMonitor: NWPathMonitor?
    @ObservationIgnored private var lastPath: NWPath?
    @ObservationIgnored private var reconnectTask: Task<Void, Never>?
    /// Messages read from the streams, waiting to be added to history together.
    @ObservationIgnored private var inbox: [(message: NtfyMessage, subId: String, token: UUID)] = []
    @ObservationIgnored private var inboxTask: Task<Void, Never>?
    @ObservationIgnored private var seenMessageIds: Set<String> = []
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    /// When the oldest change that isn't on disk yet was made.
    @ObservationIgnored private var unsavedSince: Date?
    @ObservationIgnored private var maxHistory = 1000

    // Own-message filter. Messages this app publishes are recorded in history but
    // don't notify. The stream copy can arrive before or after the publish
    // response, so while a publish to a topic is in flight the notifications of its
    // incoming messages are held until the response names the new message id (or a
    // timeout passes). The messages themselves appear in history at once.
    private static let ownMessageHoldSeconds: UInt64 = 10
    private static let maxRememberedOwnIds = 500
    @ObservationIgnored private var ownMessageIds: Set<String> = []
    @ObservationIgnored private var pendingPublishes: [String: Int] = [:]
    @ObservationIgnored private var heldMessages: [NtfyMessage] = []

    private let streamSession: URLSession = {
        let config = URLSessionConfiguration.default
        // ntfy sends a keepalive every ~45s. If nothing arrives for this long the
        // connection is dead (e.g. a silently dropped NAT mapping): fail and reconnect.
        config.timeoutIntervalForRequest = 120
        config.timeoutIntervalForResource = .infinity
        // Fail at once when the server is down, and let streamLoop retry. Waiting for
        // connectivity only ends when the Mac's network changes, so after a server restart
        // the topic stayed disconnected.
        config.waitsForConnectivity = false
        // Every topic holds a connection. The default of 6 per server left the seventh topic
        // waiting forever on servers without HTTP/2.
        config.httpMaximumConnectionsPerHost = 1000
        return URLSession(configuration: config)
    }()
    private let publishSession: URLSession = {
        let config = URLSessionConfiguration.default
        // Without any data moving: a large upload may take as long as it needs.
        config.timeoutIntervalForRequest = 60
        return URLSession(configuration: config)
    }()

    init(persistence: PersistenceService) {
        self.persistence = persistence
    }

    /// Loads persisted state and starts streaming all active subscriptions.
    func initialize(maxHistory: Int) {
        self.maxHistory = max(50, maxHistory)
        subscriptions = persistence.loadSubscriptions()
        // Newest first; older versions could save them mixed up.
        messages = persistence.loadMessages().sorted { $0.time > $1.time }
        seenMessageIds = Set(messages.map(\.id).filter { !$0.isEmpty })
        // Topics saved by older versions have no resume point or time yet: take them
        // from the newest message in history.
        for idx in subscriptions.indices where subscriptions[idx].lastMessageTime == 0 {
            guard let newest = newestMessage(for: subscriptions[idx]) else { continue }
            if (subscriptions[idx].lastMessageId ?? newest.id) == newest.id {
                subscriptions[idx].recordReceived(id: newest.id, time: newest.time)
            }
        }
        startAll()
        observeSystemEvents()
    }

    /// Reconnects every stream after the Mac wakes from sleep or the network changes
    /// (Wi-Fi, VPN, cable), instead of waiting for the old (dead) connections to time out.
    private func observeSystemEvents() {
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            // Give the network a moment to come back.
            MainActor.assumeIsolated { self?.requestReconnect(after: 3, reason: "wake") }
        }
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            Task { @MainActor in self?.networkChanged(to: path) }
        }
        monitor.start(queue: DispatchQueue(label: "Notidesk.NetworkMonitor"))
        pathMonitor = monitor
    }

    private func networkChanged(to path: NWPath) {
        let previous = lastPath
        lastPath = path
        // The first update only reports the network the app started on. While offline
        // there is nothing to reconnect to; the change that brings it back does it.
        guard let previous, previous != path, path.status == .satisfied else { return }
        requestReconnect(after: 2, reason: "network")
    }

    /// Coalesces bursts of wake and network events into one reconnect.
    private func requestReconnect(after seconds: UInt64, reason: String) {
        reconnectTask?.cancel()
        reconnectTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: seconds * 1_000_000_000)
            if Task.isCancelled { return }
            self?.reconnectAll(reason: reason)
        }
    }

    /// Restarts all streams; each resumes from its last message.
    func reconnectAll(reason: String) {
        Log.info("Reconnecting all topics (\(reason))")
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
            updated.lastMessageTime = subscriptions[idx].lastMessageTime
            subscriptions[idx] = updated
            saveSubscriptions()
            return
        }
        flushInbox()
        stop(sub)
        var updated = sub
        if let idx = subscriptions.firstIndex(where: { $0.id == sub.id }) {
            // Same server and topic: keep the resume point the editor didn't see.
            let old = subscriptions[idx]
            if ServerCredential.sameServer(old.serverUrl, sub.serverUrl), old.topic == sub.topic {
                updated.lastMessageId = old.lastMessageId
                updated.lastMessageTime = old.lastMessageTime
            } else {
                updated.lastMessageId = nil
                updated.lastMessageTime = 0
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

    func saveSubscriptions() { persistence.saveSubscriptions(subscriptions) }

    /// A saved account changed. Topics get a copy of the sign-in when they are added, so
    /// those that still have the old one take the new one; topics without their own use the
    /// account directly. All of the server's topics reconnect.
    func updateSignIn(from old: ServerCredential, to new: ServerCredential) {
        flushInbox()
        for idx in subscriptions.indices {
            let sub = subscriptions[idx]
            let onServer = [old, new].contains { ServerCredential.sameServer($0.serverUrl, sub.serverUrl) }
            guard onServer else { continue }
            if sub.authMode != .none, ServerCredential.sameServer(new.serverUrl, sub.serverUrl),
               sub.authorizationHeader() == old.authorizationHeader() {
                subscriptions[idx].authMode = new.authMode
                subscriptions[idx].token = new.token
                subscriptions[idx].username = new.username
                subscriptions[idx].password = new.password
            }
            stop(subscriptions[idx])
            start(subscriptions[idx])
        }
        saveSubscriptions()
    }

    func startAll() { for sub in subscriptions { start(sub) } }

    func stopAll() {
        flushInbox()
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
        var loggedError: String? // a server that stays down is logged once
        func report(_ status: ConnectionStatus, _ error: String?) {
            guard streamTokens[subId] == token else { return }
            setStatus(subId, status, error)
        }

        while !Task.isCancelled {
            guard let sub = subscriptions.first(where: { $0.id == subId }) else { break }
            report(.connecting, nil)
            openedStreams[token] = nil
            var refused: ServerError?
            do {
                try await streamOnce(sub: sub, sinceId: resumePoint(for: sub), token: token)
            } catch is CancellationError {
                break
            } catch let error as URLError where error.code == .cancelled {
                break
            } catch {
                refused = error as? ServerError
                if openedStreams[token] != nil || loggedError != error.localizedDescription {
                    loggedError = error.localizedDescription
                    Log.error("A topic's connection failed", error)
                }
                report(.error, error.localizedDescription)
            }

            if Task.isCancelled { break }
            // The next connection resumes after the messages read so far.
            flushInbox()

            // A connection that got as far as "open" was healthy: start backing off
            // from scratch. Repeated failures back off up to 30s, or 5 minutes when the
            // server refuses us: asking again soon only makes a rate limit last longer.
            let opened = openedStreams[token] != nil
            attempt = opened ? 1 : min(attempt + 1, 9)
            var delaySeconds = min(refused?.retrySlowly == true ? 300 : 30, Int(pow(2.0, Double(attempt))))
            if let wait = refused?.retryAfter { delaySeconds = max(delaySeconds, min(wait, 600)) }
            if !opened { report(.error, lastErrors[subId] ?? String(localized: "Reconnecting…")) }
            do {
                try await Task.sleep(nanoseconds: UInt64(delaySeconds) * 1_000_000_000)
            } catch {
                break
            }
        }
        openedStreams[token] = nil
        report(.disconnected, nil)
    }

    /// Where a stream resumes: the persisted last message id, or for a topic without
    /// one, the newest message in history for that topic.
    private func resumePoint(for sub: Subscription) -> String? {
        if let id = sub.lastMessageId, !id.isEmpty { return id }
        return newestMessage(for: sub)?.id
    }

    private func newestMessage(for sub: Subscription) -> NtfyMessage? {
        messages.first {
            $0.topic == sub.topic && ServerCredential.sameServer($0.serverUrl, sub.serverUrl) && !$0.id.isEmpty
        }
    }

    private func streamOnce(sub: Subscription, sinceId: String?, token: UUID) async throws {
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

        let id = sub.id, serverUrl = sub.serverUrl
        try await Self.readStream(streamSession, request, onOpen: { [weak self] time in
            self?.streamOpened(id, token, time)
        }, onMessage: { [weak self] msg in
            var msg = msg
            msg.serverUrl = serverUrl
            self?.enqueue(msg, id, token)
        })
    }

    /// Reads one connection until it closes. Runs off the main actor, so parsing a long
    /// backlog doesn't block the UI.
    private nonisolated static func readStream(
        _ session: URLSession, _ request: URLRequest,
        onOpen: @MainActor @Sendable (Int64) -> Void,
        onMessage: @MainActor @Sendable (NtfyMessage) -> Void
    ) async throws {
        let (bytes, response) = try await session.bytes(for: request, delegate: RedirectGuard.shared)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard (200..<300).contains(http.statusCode) else {
            var body = Data()
            for try await byte in bytes {
                body.append(byte)
                if body.count >= 4096 { break }
            }
            throw ServerError(response: http, body: body)
        }

        let decoder = JSONDecoder()
        var line = Data()
        // Not `bytes.lines`: it also breaks at U+0085 and U+2028, which JSON allows in a text.
        for try await byte in bytes {
            guard byte == UInt8(ascii: "\n") else {
                line.append(byte)
                continue
            }
            if Task.isCancelled { break }
            defer { line.removeAll(keepingCapacity: true) }
            guard !line.isEmpty, let msg = try? decoder.decode(NtfyMessage.self, from: line) else { continue }

            switch msg.event {
            case "open": await onOpen(msg.time)
            case "message": await onMessage(msg)
            default: break  // keepalive, poll_request, etc.
            }
        }
    }

    private func streamOpened(_ subId: String, _ token: UUID, _ time: Int64) {
        guard streamTokens[subId] == token else { return }
        let openedAt = time > 0 ? time : Int64(Date().timeIntervalSince1970)
        openedStreams[token] = openedAt
        setStatus(subId, .connected, nil)
        // A topic without any message yet has no resume point. Remember the time, or what is
        // sent while the app is closed is never fetched.
        if let idx = subscriptions.firstIndex(where: { $0.id == subId }),
           resumePoint(for: subscriptions[idx]) == nil {
            subscriptions[idx].lastMessageId = String(openedAt)
            debouncedSave()
        }
    }

    /// Queues a received message. After a long sleep hundreds arrive at once; adding
    /// them together updates the window and the saved history once instead of each time.
    private func enqueue(_ msg: NtfyMessage, _ subId: String, _ token: UUID) {
        inbox.append((msg, subId, token))
        guard inboxTask == nil else { return }
        inboxTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 50_000_000)
            if Task.isCancelled { return }
            self?.flushInbox()
        }
    }

    /// Adds the queued messages to history and raises their notifications.
    private func flushInbox() {
        inboxTask?.cancel()
        inboxTask = nil
        guard !inbox.isEmpty else { return }
        let received = inbox
        inbox = []

        var subs = subscriptions
        var fresh: [NtfyMessage] = []
        var notify: [NtfyMessage] = []
        for (msg, subId, token) in received {
            // The topic was removed or edited after this message was read.
            guard streamTokens[subId] == token,
                  let idx = subs.firstIndex(where: { $0.id == subId }) else { continue }
            if !msg.id.isEmpty {
                // Only a replay can bring a message back. One sent with a delay carries the
                // time it was planned for, which may be older than the newest message.
                let replayed = msg.time < (openedStreams[token] ?? .max) - 60
                if seenMessageIds.contains(msg.id) || (replayed && subs[idx].alreadyReceived(time: msg.time)) { continue }
                seenMessageIds.insert(msg.id)
                subs[idx].recordReceived(id: msg.id, time: msg.time)
            }
            fresh.append(msg)
            if !msg.id.isEmpty, ownMessageIds.remove(msg.id) != nil { continue }
            if pendingPublishes[publishKey(msg.serverUrl, msg.topic), default: 0] > 0 {
                hold(msg)
            } else {
                notify.append(msg)
            }
        }
        guard !fresh.isEmpty else { return }
        subscriptions = subs
        // Newest first, by time: topics catching up side by side used to end up mixed.
        var history = messages
        for msg in fresh {
            history.insert(msg, at: history.firstIndex { $0.time <= msg.time } ?? history.count)
        }
        messages = history
        trimHistory()
        debouncedSave()
        if !notify.isEmpty { onMessages?(notify) }
    }

    /// Holds back a message's notification while it may turn out to be our own.
    private func hold(_ msg: NtfyMessage) {
        heldMessages.append(msg)
        let id = msg.id
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: Self.ownMessageHoldSeconds * 1_000_000_000)
            self?.releaseHeld { $0.id == id }
        }
    }

    /// Notifies for the held messages matching `predicate`: they are someone else's.
    private func releaseHeld(where predicate: (NtfyMessage) -> Bool) {
        let release = heldMessages.filter(predicate)
        guard !release.isEmpty else { return }
        heldMessages.removeAll(where: predicate)
        onMessages?(release)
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
                heldMessages.remove(at: idx)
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
        let excess = messages.count - maxHistory
        guard excess > 0 else { return }
        for removed in messages.suffix(excess) { seenMessageIds.remove(removed.id) }
        messages.removeLast(excess)
    }

    /// The messages of a topic, newest first.
    func messages(serverUrl: String, topic: String) -> [NtfyMessage] {
        messages.filter { $0.topic == topic && ServerCredential.sameServer($0.serverUrl, serverUrl) }
    }

    /// Removes messages from history. Their ids stay known, so a reconnect can't bring them back.
    func deleteMessages(_ deleted: [NtfyMessage]) {
        guard !deleted.isEmpty else { return }
        let set = Set(deleted)
        messages.removeAll { set.contains($0) }
        debouncedSave()
        onDeleted?(deleted)
    }

    /// Schedules a write of the history and the subscriptions (which carry the resume
    /// points) 1.5s after the last change, but at most 10s after the first one, so a topic
    /// with steady traffic is saved too. The arrays are read when
    /// the write starts: holding a copy meanwhile would make every change copy them.
    private func debouncedSave() {
        saveTask?.cancel()
        let first = unsavedSince ?? Date()
        unsavedSince = first
        let delay = max(0, min(1.5, 10 + first.timeIntervalSinceNow))
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard let self, !Task.isCancelled else { return }
            self.save()
        }
    }

    /// Persists the current history and resume points (e.g. on shutdown). Written in this
    /// order: a resume point saved without its message would lose the message.
    func save() {
        saveTask?.cancel()
        unsavedSince = nil
        persistence.saveMessages(messages)
        persistence.saveSubscriptions(subscriptions)
    }

    /// The message with this id from this server, if it is still in history.
    func message(id: String, serverUrl: String) -> NtfyMessage? {
        messages.first { $0.id == id && ServerCredential.sameServer($0.serverUrl, serverUrl) }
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

        let file = o.localFile
        if let file, !FileManager.default.isReadableFile(atPath: file.path) {
            // Moved or deleted since it was chosen: don't send the message without it.
            return (false, String(localized: "The file “\(file.lastPathComponent)” can't be read."))
        }
        let uploadingFile = file != nil

        var request = URLRequest(url: url)
        request.httpMethod = uploadingFile ? "PUT" : "POST"

        func header(_ name: String, _ value: String?) {
            if let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                request.setValue(HeaderText.encode(value), forHTTPHeaderField: name)
            }
        }

        if let file {
            header("Filename", o.filename?.isEmpty == false ? o.filename : file.lastPathComponent)
            // The body is the file, so the text travels in a header, which can't hold a line
            // break; ntfy turns "\\n" back into one.
            header("Message", o.message.replacingOccurrences(of: "\r\n", with: "\n")
                .replacingOccurrences(of: "\n", with: "\\n"))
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

        // A message scheduled for later is a reminder to oneself: it should notify.
        let own = own && (o.delay ?? "").trimmingCharacters(in: .whitespaces).isEmpty
        let key = publishKey(o.serverUrl, o.topic)
        if own { beginOwnPublish(key) }
        var publishedId: String?
        defer { if own { endOwnPublish(key, messageId: publishedId) } }

        do {
            let (data, response) = if let file {
                // From disk, piece by piece: reading it first froze the window and took its size in memory.
                try await publishSession.upload(for: request, fromFile: file, delegate: RedirectGuard.shared)
            } else {
                try await publishSession.data(for: request, delegate: RedirectGuard.shared)
            }
            guard let http = response as? HTTPURLResponse else { return (false, String(localized: "No response.")) }
            guard (200..<300).contains(http.statusCode) else {
                return (false, ServerError(response: http, body: data).localizedDescription)
            }
            // ntfy always answers with the message. Anything else is a web page: an http://
            // address redirected to https turns the POST into a plain GET.
            publishedId = (try? JSONDecoder().decode(NtfyMessage.self, from: data))?.id
            guard publishedId?.isEmpty == false else {
                return (false, String(localized: "The server didn't confirm the message. Check the server URL: an http:// address may need to be https://."))
            }
            return (true, nil)
        } catch let error as URLError where error.code == .cancelled {
            return (false, String(localized: "Canceled."))
        } catch let error as URLError where uploadingFile && error.code == .networkConnectionLost {
            // Over HTTP/1.1 a server that refuses the size just hangs up.
            Log.error("An upload was interrupted", error)
            return (false, String(localized: "The connection closed during the upload. The file may be too large for this server."))
        } catch {
            Log.error("Publishing failed", error)
            return (false, error.localizedDescription)
        }
    }

    /// Convenience publish that resolves auth from a matching subscription.
    @discardableResult
    func publishQuick(serverUrl: String, topic: String, message: String,
                      title: String? = nil, priority: Int = 3, tags: String? = nil,
                      own: Bool = true) async -> (success: Bool, error: String?) {
        let match = subscriptions.first {
            ServerCredential.sameServer($0.serverUrl, serverUrl) && $0.topic == topic
        }
        return await publish(PublishOptions(
            serverUrl: serverUrl, topic: topic, message: message,
            title: title, priority: priority, tags: tags,
            authMode: match?.authMode ?? .none,
            token: match?.token, username: match?.username, password: match?.password), own: own)
    }

    /// The Authorization header used for a topic: the topic's own sign-in if subscribed,
    /// else a saved account for the server, else nil.
    func authorization(serverUrl: String, topic: String) -> String? {
        let sub = subscriptions.first {
            $0.topic == topic && ServerCredential.sameServer($0.serverUrl, serverUrl)
        }
        return sub?.authorizationHeader() ?? resolveCredentialHeader(serverUrl)
    }

    /// The Authorization header for loading a message's icon or attachment, or nil.
    /// Whoever publishes to a topic chooses these URLs, so credentials are only sent to
    /// the server the message came from.
    func authorization(for url: URL, of message: NtfyMessage) -> String? {
        guard MessageLinks.isOnServer(url, message.serverUrl) else { return nil }
        return authorization(serverUrl: message.serverUrl, topic: message.topic)
    }

    private func resolveCredentialHeader(_ serverUrl: String) -> String? {
        for c in credentialsProvider() where ServerCredential.sameServer(c.serverUrl, serverUrl) {
            if let header = c.authorizationHeader() { return header }
        }
        return nil
    }
}
