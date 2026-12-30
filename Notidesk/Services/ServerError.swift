import Foundation

/// A request the ntfy server refused, with a text the user can act on.
struct ServerError: LocalizedError {
    let status: Int
    /// Seconds the server asked to wait (Retry-After), if it did.
    let retryAfter: Int?
    private let detail: String?

    /// `body` is ntfy's JSON answer, e.g. {"code":40101,"http":401,"error":"unauthorized"}.
    init(response: HTTPURLResponse, body: Data) {
        status = response.statusCode
        retryAfter = response.value(forHTTPHeaderField: "Retry-After").flatMap(Int.init)
        struct Answer: Decodable { let error: String? }
        detail = (try? JSONDecoder().decode(Answer.self, from: body))?.error
    }

    /// Trying again soon can't help: wrong sign-in, or too many requests or connections.
    var retrySlowly: Bool { [401, 403, 429].contains(status) }

    var errorDescription: String? {
        switch status {
        case 401, 403:
            return String(localized: "The server refused access (HTTP \(status)). Check the sign-in for this topic.")
        case 413:
            return String(localized: "The file is too large for this server, or its upload limit is used up (HTTP \(status)).")
        case 429:
            return String(localized: "Too many requests or connections for this server (HTTP \(status)). Try again later.")
        default:
            guard let detail, !detail.isEmpty else { return "HTTP \(status)" }
            return "HTTP \(status): \(detail.prefix(200))"
        }
    }
}

/// Header values as ntfy expects them.
enum HeaderText {
    /// URLSession only sends Latin-1 headers and cuts a value at the first other character
    /// ("Yedek başarısız" arrived as "Yedek ba"). ntfy decodes RFC 2047 words, so anything
    /// that isn't plain ASCII goes out as one. A line break would end the header.
    static func encode(_ value: String) -> String {
        let oneLine = value.replacingOccurrences(of: "\r\n", with: "\n")
            .split(whereSeparator: { $0 == "\n" || $0 == "\r" }).joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        if oneLine.unicodeScalars.allSatisfy({ $0.value >= 0x20 && $0.value < 0x7F }) { return oneLine }
        return "=?UTF-8?B?\(Data(oneLine.utf8).base64EncodedString())?="
    }
}
