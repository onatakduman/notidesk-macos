import AppKit
import Foundation

/// Rules for URLs that come from message content (click links, attachments, icons,
/// action buttons, Markdown links).
///
/// Anyone who can publish to a topic controls these values; on public servers that is
/// anyone who knows the topic name. Only web and mail links are opened, so a click can't
/// open a local file or an arbitrary app's URL scheme, and a server's credentials are
/// only sent to that server.
enum MessageLinks {
    /// True for links that may be opened: http, https and mailto.
    static func isSafe(_ url: URL) -> Bool {
        isWeb(url) || url.scheme?.lowercased() == "mailto"
    }

    /// True for http(s) URLs with a host (images, attachments, HTTP actions).
    static func isWeb(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return false }
        return !(url.host ?? "").isEmpty
    }

    /// Parses `string` and returns it only if it is safe to open.
    static func safeURL(_ string: String?) -> URL? { parse(string, isSafe) }

    /// Parses `string` and returns it only if it is an http(s) URL.
    static func webURL(_ string: String?) -> URL? { parse(string, isWeb) }

    private static func parse(_ string: String?, _ allowed: (URL) -> Bool) -> URL? {
        guard let s = string?.trimmingCharacters(in: .whitespacesAndNewlines),
              let url = URL(string: s), allowed(url) else { return nil }
        return url
    }

    /// Opens a URL from message content; anything but http/https/mailto is ignored.
    @discardableResult
    static func open(_ url: URL) -> Bool {
        guard isSafe(url) else {
            NSLog("Notidesk: refusing to open a \(url.scheme ?? "relative") link from a message")
            return false
        }
        return NSWorkspace.shared.open(url)
    }

    /// True when `url` has the server's scheme, host, port and base path.
    static func isOnServer(_ url: URL, _ serverUrl: String) -> Bool {
        guard let server = webURL(serverUrl), isWeb(url), sameOrigin(url, server) else { return false }
        // A server hosted under a path (https://example.com/ntfy) owns only that path.
        // `path` is percent-decoded, so an encoded ".." is caught here too.
        let path = url.path
        if path.split(whereSeparator: { $0 == "/" || $0 == "\\" }).contains("..") { return false }
        var base = server.path.lowercased()
        while base.hasSuffix("/") { base.removeLast() }
        return base.isEmpty || path.lowercased().hasPrefix(base + "/")
    }

    static func sameOrigin(_ a: URL, _ b: URL) -> Bool {
        guard let schemeA = a.scheme?.lowercased(), let schemeB = b.scheme?.lowercased(),
              let hostA = a.host?.lowercased(), let hostB = b.host?.lowercased() else { return false }
        func port(_ url: URL, _ scheme: String) -> Int { url.port ?? (scheme == "https" ? 443 : 80) }
        return schemeA == schemeB && hostA == hostB && port(a, schemeA) == port(b, schemeB)
    }
}

/// Drops the Authorization header when a server redirects to another origin (for example
/// attachment storage). `URLSession` does this today, but doesn't document it.
final class RedirectGuard: NSObject, URLSessionTaskDelegate {
    static let shared = RedirectGuard()

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        guard let from = task.originalRequest?.url, let to = request.url,
              MessageLinks.sameOrigin(from, to) else {
            var stripped = request
            stripped.setValue(nil, forHTTPHeaderField: "Authorization")
            return stripped
        }
        return request
    }
}
