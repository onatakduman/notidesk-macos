import Foundation
import AppKit

/// Executes ntfy message action buttons. Mirrors the ntfy clients:
/// - `view`: opens the URL.
/// - `http`: sends the configured HTTP request (default POST) with its headers and body.
/// - `copy`: copies the value to the clipboard.
/// - `broadcast`: Android-only intent; not shown on macOS.
/// See https://docs.ntfy.sh/publish/#action-buttons
enum ActionRunner {
    enum Outcome: Equatable {
        case done
        /// Nothing happened (unknown action, link that can't be opened).
        case ignored
        /// An HTTP action failed, with the reason to show the user.
        case failed(String)
    }

    private static func kind(_ action: NtfyAction) -> String {
        (action.action ?? "").trimmingCharacters(in: .whitespaces).lowercased()
    }

    @MainActor
    static func run(_ action: NtfyAction) async -> Outcome {
        switch kind(action) {
        case "view":
            guard let url = MessageLinks.safeURL(action.url) else { return .ignored }
            return MessageLinks.open(url) ? .done : .ignored
        case "http":
            return await performHTTP(action)
        case "copy":
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(copyValue(action), forType: .string)
            return .done
        default:
            return .ignored
        }
    }

    private static func copyValue(_ action: NtfyAction) -> String { action.value ?? action.body ?? "" }

    /// True if this action has an effect on a Mac (so the UI shows a button).
    static func isActionable(_ action: NtfyAction) -> Bool {
        switch kind(action) {
        case "view": return MessageLinks.safeURL(action.url) != nil
        case "http": return MessageLinks.webURL(action.url) != nil
        case "copy": return !copyValue(action).isEmpty
        default: return false
        }
    }

    /// True if the action brings another app to the front.
    static func opensLink(_ action: NtfyAction) -> Bool { kind(action) == "view" }

    static func label(for action: NtfyAction) -> String {
        let label = (action.label ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return label.isEmpty ? String(localized: "Open") : label
    }

    /// Short description of what a button does, for tooltips.
    static func help(for action: NtfyAction) -> String {
        switch kind(action) {
        case "view": return String(localized: "Open \(action.url ?? "")")
        case "http": return "\((action.method ?? "POST").uppercased()) \(action.url ?? "")"
        case "copy": return String(localized: "Copy to clipboard")
        default: return ""
        }
    }

    private static func performHTTP(_ action: NtfyAction) async -> Outcome {
        guard let url = MessageLinks.webURL(action.url) else {
            return .failed(String(localized: "The action has no valid http(s) URL."))
        }
        var request = URLRequest(url: url, timeoutInterval: 30)
        let method = (action.method ?? "").trimmingCharacters(in: .whitespaces)
        request.httpMethod = (method.isEmpty ? "POST" : method).uppercased()
        for (name, value) in action.headers ?? [:] {
            request.setValue(value, forHTTPHeaderField: name)
        }
        if let body = action.body, !body.isEmpty { request.httpBody = Data(body.utf8) }
        do {
            let (_, response) = try await URLSession.shared.data(for: request, delegate: RedirectGuard.shared)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                NSLog("Notidesk http action returned HTTP \(http.statusCode)")
                return .failed(String(localized: "\(url.host ?? "") answered HTTP \(http.statusCode)."))
            }
            return .done
        } catch {
            NSLog("Notidesk http action failed: \(error.localizedDescription)")
            return .failed(error.localizedDescription)
        }
    }
}
