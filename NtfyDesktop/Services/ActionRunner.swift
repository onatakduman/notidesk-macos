import Foundation
import AppKit

/// Executes ntfy message action buttons. Mirrors the ntfy clients:
/// - `view`: opens the URL.
/// - `http`: performs the configured HTTP request (default POST).
/// - `broadcast`: Android-only intent; ignored on macOS.
/// See https://docs.ntfy.sh/publish/#action-buttons
enum ActionRunner {
    static func run(_ action: NtfyAction) {
        let type = (action.action ?? "").lowercased()
        switch type {
        case "view":
            if let s = action.url, let url = URL(string: s), url.scheme != nil {
                NSWorkspace.shared.open(url)
            }
        case "http":
            performHTTP(urlString: action.url, method: action.method, body: action.body)
        default:
            break  // broadcast / unknown — no desktop equivalent
        }
    }

    /// True if this action has a desktop-actionable effect (so the UI can show a button).
    static func isActionable(_ action: NtfyAction) -> Bool {
        let type = (action.action ?? "").lowercased()
        return (type == "view" || type == "http") && (action.url.map { URL(string: $0) != nil } ?? false)
    }

    static func performHTTP(urlString: String?, method: String?, body: String?) {
        guard let urlString, let url = URL(string: urlString), url.scheme != nil else { return }
        var request = URLRequest(url: url)
        request.httpMethod = (method?.isEmpty == false ? method! : "POST").uppercased()
        if let body, !body.isEmpty { request.httpBody = body.data(using: .utf8) }
        URLSession.shared.dataTask(with: request) { _, _, error in
            if let error { NSLog("http action failed: \(error.localizedDescription)") }
        }.resume()
    }
}
