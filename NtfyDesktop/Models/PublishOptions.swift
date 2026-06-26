import Foundation

/// All the options for a single publish request. Maps to the ntfy publish
/// headers (see https://docs.ntfy.sh/publish/). Auth is optional here; the
/// manager falls back to a saved credential matching the server.
struct PublishOptions {
    var serverUrl: String = "https://ntfy.sh"
    var topic: String = ""
    var message: String = ""
    var title: String?
    /// 1-5 (3 = default).
    var priority: Int = 3
    /// Comma-separated tags/emoji shortcodes (X-Tags).
    var tags: String?
    /// Render the body as Markdown (text/markdown).
    var markdown: Bool = false
    /// Click URL opened when the notification is tapped (X-Click).
    var click: String?
    /// URL of a file to attach by reference (X-Attach).
    var attachUrl: String?
    /// Override/derived filename (X-Filename).
    var filename: String?
    /// Local file to upload via PUT (the file becomes the body).
    var localFilePath: String?
    /// Forward a copy to this email address (X-Email).
    var email: String?
    /// Delayed delivery: a duration ("30min"), timestamp, or natural language (X-Delay).
    var delay: String?
    /// Icon URL (X-Icon).
    var icon: String?
    /// Raw X-Actions header value (e.g. "view, Open, https://...").
    var actions: String?

    // Optional explicit auth; otherwise resolved from saved credentials by server.
    var authMode: AuthMode = .none
    var token: String?
    var username: String?
    var password: String?
}
