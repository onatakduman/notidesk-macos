import Foundation
import AppKit

/// Executes ntfy message action buttons. Mirrors the ntfy clients:
/// - `view`: opens the URL.
/// - `http`: sends the configured HTTP request (default POST) with its headers and body.
/// - `copy`: copies the value to the clipboard.
/// - `broadcast`: Android-only intent; not shown on macOS.
/// See https://docs.ntfy.sh/publish/#action-buttons
enum ActionRunner {
    static func run(_ action: NtfyAction) {
        switch (action.action ?? "").lowercased() {
        case "view":
            if let s = action.url, let url = URL(string: s), url.scheme != nil {
                NSWorkspace.shared.open(url)
            }
        case "http":
            performHTTP(action)
        case "copy":
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(action.value ?? action.body ?? "", forType: .string)
        default:
            break
        }
    }

    /// True if this action has an effect on a Mac (so the UI shows a button).
    static func isActionable(_ action: NtfyAction) -> Bool {
        switch (action.action ?? "").lowercased() {
        case "view", "http":
            guard let s = action.url, let url = URL(string: s) else { return false }
            return url.scheme != nil
        case "copy":
            return !(action.value ?? action.body ?? "").isEmpty
        default:
            return false
        }
    }

    /// Short description of what a button does, for tooltips.
    static func help(for action: NtfyAction) -> String {
        switch (action.action ?? "").lowercased() {
        case "view": return String(localized: "Open \(action.url ?? "")")
        case "http": return "\((action.method ?? "POST").uppercased()) \(action.url ?? "")"
        case "copy": return String(localized: "Copy to clipboard")
        default: return ""
        }
    }

    static func performHTTP(_ action: NtfyAction) {
        guard let s = action.url, let url = URL(string: s), url.scheme != nil else { return }
        var request = URLRequest(url: url, timeoutInterval: 30)
        let method = (action.method ?? "").trimmingCharacters(in: .whitespaces)
        request.httpMethod = (method.isEmpty ? "POST" : method).uppercased()
        for (name, value) in action.headers ?? [:] {
            request.setValue(value, forHTTPHeaderField: name)
        }
        if let body = action.body, !body.isEmpty { request.httpBody = Data(body.utf8) }
        URLSession.shared.dataTask(with: request) { _, response, error in
            if let error {
                NSLog("Notidesk http action failed: \(error.localizedDescription)")
            } else if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                NSLog("Notidesk http action returned HTTP \(http.statusCode)")
            }
        }.resume()
    }
}
