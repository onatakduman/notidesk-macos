import Foundation

/// Saved authentication for a server, managed under Settings. Acts as a fallback
/// for any subscription or publish to that server that doesn't carry its own
/// auth (mirrors ntfy's "Users" in the web app settings).
struct ServerCredential: Codable, Identifiable, Hashable {
    var id: String = UUID().uuidString
    var serverUrl: String = "https://ntfy.sh"
    var authMode: AuthMode = .usernamePassword
    var token: String = ""
    var username: String = ""
    var password: String = ""

    init(id: String = UUID().uuidString,
         serverUrl: String = "https://ntfy.sh",
         authMode: AuthMode = .usernamePassword,
         token: String = "",
         username: String = "",
         password: String = "") {
        self.id = id
        self.serverUrl = serverUrl
        self.authMode = authMode
        self.token = token
        self.username = username
        self.password = password
    }

    // Tolerant decoding so older/partial files still load.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        serverUrl = try c.decodeIfPresent(String.self, forKey: .serverUrl) ?? "https://ntfy.sh"
        authMode = try c.decodeIfPresent(AuthMode.self, forKey: .authMode) ?? .usernamePassword
        token = try c.decodeIfPresent(String.self, forKey: .token) ?? ""
        username = try c.decodeIfPresent(String.self, forKey: .username) ?? ""
        password = try c.decodeIfPresent(String.self, forKey: .password) ?? ""
    }

    /// "user @ host" style label used in the settings list.
    var displayName: String {
        let host = URL(string: serverUrl)?.host ?? serverUrl
        let who: String
        switch authMode {
        case .token: who = "token"
        case .usernamePassword: who = username.isEmpty ? "user" : username
        case .none: who = "none"
        }
        return "\(who) @ \(host)"
    }

    /// The server's host name, e.g. "ntfy.example.com".
    var hostLabel: String { URL(string: serverUrl)?.host ?? serverUrl }

    /// How this account signs in, e.g. "alice" or String(localized: "Access token").
    var authSummary: String {
        switch authMode {
        case .token: return String(localized: "Access token")
        case .usernamePassword: return username.isEmpty ? String(localized: "Username & password") : username
        case .none: return String(localized: "No sign-in")
        }
    }

    /// Label for server pickers: "ntfy.example.com — alice".
    var pickerLabel: String { "\(hostLabel) — \(authSummary)" }

    /// Builds the `Authorization` header value, or nil if not usable.
    func authorizationHeader() -> String? {
        buildAuthorizationHeader(mode: authMode, token: token, username: username, password: password)
    }

    /// True if two server URLs refer to the same host (ignoring trailing slash/case).
    static func sameServer(_ a: String, _ b: String) -> Bool {
        let na = a.hasSuffix("/") ? String(a.dropLast()) : a
        let nb = b.hasSuffix("/") ? String(b.dropLast()) : b
        return na.caseInsensitiveCompare(nb) == .orderedSame
    }
}
