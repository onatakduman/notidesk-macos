import Foundation

/// How a subscription or publish request authenticates against the ntfy server.
enum AuthMode: Int, Codable, CaseIterable, Hashable {
    /// No authentication header is sent.
    case none = 0
    /// Bearer token: `Authorization: Bearer tk_...`.
    case token = 1
    /// Basic auth: `Authorization: Basic base64(user:pass)`.
    case usernamePassword = 2
}

/// Builds an `Authorization` header value from raw auth fields, or nil if unusable.
func buildAuthorizationHeader(mode: AuthMode, token: String, username: String, password: String) -> String? {
    switch mode {
    case .token:
        let t = token.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : "Bearer \(t)"
    case .usernamePassword:
        guard !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let raw = "\(username):\(password)"
        let b64 = Data(raw.utf8).base64EncodedString()
        return "Basic \(b64)"
    case .none:
        return nil
    }
}
