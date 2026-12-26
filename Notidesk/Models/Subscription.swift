import Foundation

/// Runtime connection state for a subscription's streaming connection.
enum ConnectionStatus: Hashable {
    case disconnected
    case connecting
    case connected
    case error
}

/// A single ntfy topic subscription: which server and topic to stream, plus
/// optional authentication. Only the persisted fields live here; runtime
/// connection status is tracked separately in `SubscriptionManager`.
struct Subscription: Codable, Identifiable, Hashable {
    var id: String = UUID().uuidString
    var serverUrl: String = "https://ntfy.sh"
    var topic: String = ""
    var authMode: AuthMode = .none
    var token: String = ""
    var username: String = ""
    var password: String = ""
    /// When true, messages still stream and record to history, but no notification
    /// is raised for them (per-topic mute).
    var isMuted: Bool = false
    /// Optional user-chosen display name that overrides the raw topic in the UI.
    var label: String?
    /// Id of the newest message received on this topic. The stream resumes after
    /// it (`since=`), so messages sent while the app was closed are fetched, and
    /// deleting a message locally doesn't make it come back.
    var lastMessageId: String?
    /// Unix time of the newest message received on this topic (see `alreadyReceived`).
    var lastMessageTime: Int64 = 0
    /// SF Symbol shown in the topic's avatar; nil shows the first letter.
    var symbol: String?
    /// Avatar colour as "#RRGGBB"; nil picks one from the topic name.
    var colorHex: String?

    init(id: String = UUID().uuidString,
         serverUrl: String = "https://ntfy.sh",
         topic: String = "",
         authMode: AuthMode = .none,
         token: String = "",
         username: String = "",
         password: String = "",
         isMuted: Bool = false,
         label: String? = nil) {
        self.id = id
        self.serverUrl = serverUrl
        self.topic = topic
        self.authMode = authMode
        self.token = token
        self.username = username
        self.password = password
        self.isMuted = isMuted
        self.label = label
    }

    // Tolerant decoding for forward/backward compatibility.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        serverUrl = try c.decodeIfPresent(String.self, forKey: .serverUrl) ?? "https://ntfy.sh"
        topic = try c.decodeIfPresent(String.self, forKey: .topic) ?? ""
        authMode = try c.decodeIfPresent(AuthMode.self, forKey: .authMode) ?? .none
        token = try c.decodeIfPresent(String.self, forKey: .token) ?? ""
        username = try c.decodeIfPresent(String.self, forKey: .username) ?? ""
        password = try c.decodeIfPresent(String.self, forKey: .password) ?? ""
        isMuted = try c.decodeIfPresent(Bool.self, forKey: .isMuted) ?? false
        label = try c.decodeIfPresent(String.self, forKey: .label)
        lastMessageId = try c.decodeIfPresent(String.self, forKey: .lastMessageId)
        lastMessageTime = try c.decodeIfPresent(Int64.self, forKey: .lastMessageTime) ?? 0
        symbol = try c.decodeIfPresent(String.self, forKey: .symbol)
        colorHex = try c.decodeIfPresent(String.self, forKey: .colorHex)
    }

    /// True for a message older than the newest one received. When the resume id is no
    /// longer in the server's cache, ntfy answers with every message it still has; the
    /// older ones were received before, so if they aren't in history any more the user
    /// deleted them (or they were trimmed) and they must not come back.
    func alreadyReceived(time: Int64) -> Bool { time > 0 && time < lastMessageTime }

    /// Moves the resume point to a newly received message.
    mutating func recordReceived(id: String, time: Int64) {
        lastMessageId = id
        lastMessageTime = max(lastMessageTime, time)
    }

    /// "topic@server" style display label, e.g. "alerts@ntfy.sh".
    var displayName: String {
        let host = URL(string: serverUrl)?.host ?? serverUrl
        return topic.isEmpty ? host : "\(topic)@\(host)"
    }

    /// The sidebar label: the override if set, otherwise the raw topic.
    var displayLabel: String {
        if let label, !label.trimmingCharacters(in: .whitespaces).isEmpty { return label }
        return topic
    }

    var hostLabel: String { URL(string: serverUrl)?.host ?? serverUrl }

    /// True when two configs stream the same thing (only cosmetic fields differ).
    func sameConnection(as other: Subscription) -> Bool {
        ServerCredential.sameServer(serverUrl, other.serverUrl) && topic == other.topic
            && authMode == other.authMode && token == other.token
            && username == other.username && password == other.password
    }

    func authorizationHeader() -> String? {
        buildAuthorizationHeader(mode: authMode, token: token, username: username, password: password)
    }
}
