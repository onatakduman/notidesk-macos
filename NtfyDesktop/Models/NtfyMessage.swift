import Foundation

/// A file attached to a message (uploaded to ntfy or linked by URL).
struct NtfyAttachment: Codable, Hashable {
    var name: String?
    var url: String?
    /// MIME type, e.g. "image/png". Only set for files uploaded to the server.
    var type: String?
    /// Size in bytes. Only set for files uploaded to the server.
    var size: Int64?
    /// Unix seconds after which the server deletes the file.
    var expires: Int64?
}

/// An action button attached to a message (view/http/broadcast/copy).
/// See https://docs.ntfy.sh/publish/#action-buttons
struct NtfyAction: Codable, Hashable {
    var id: String?
    var action: String?
    var label: String?
    var url: String?
    var method: String?
    var headers: [String: String]?
    var body: String?
    /// Value placed on the clipboard by a "copy" action.
    var value: String?
    /// Dismiss the notification after the action runs.
    var clear: Bool?
}

/// A message object as delivered by the ntfy streaming JSON endpoint
/// (`<server>/<topic>/json`), one JSON object per line.
/// See https://docs.ntfy.sh/subscribe/api/#json-message-format.
struct NtfyMessage: Codable, Identifiable, Hashable {
    var id: String = ""
    /// Message timestamp, unix seconds.
    var time: Int64 = 0
    /// Unix seconds after which the server drops the message from its cache.
    var expires: Int64?
    /// "message" | "keepalive" | "open" | "poll_request".
    var event: String = ""
    var topic: String = ""
    var message: String?
    var title: String?
    /// 1=min, 2=low, 3=default, 4=high, 5=max.
    var priority: Int = 3
    var tags: [String]?
    var click: String?
    /// Icon URL shown alongside the message.
    var icon: String?
    /// "text/markdown" when the message body should be rendered as Markdown.
    var contentType: String?
    var attachment: NtfyAttachment?
    var actions: [NtfyAction]?
    /// Server this message arrived from. Set locally so history can be displayed
    /// and filtered per server/topic.
    var serverUrl: String = ""

    enum CodingKeys: String, CodingKey {
        case id, time, expires, event, topic, message, title, priority, tags, click, icon
        case contentType = "content_type"
        case attachment, actions, serverUrl
    }

    init() {}

    // Tolerant decoding: the streaming payload omits most optional fields.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? ""
        time = try c.decodeIfPresent(Int64.self, forKey: .time) ?? 0
        expires = try c.decodeIfPresent(Int64.self, forKey: .expires)
        event = try c.decodeIfPresent(String.self, forKey: .event) ?? ""
        topic = try c.decodeIfPresent(String.self, forKey: .topic) ?? ""
        message = try c.decodeIfPresent(String.self, forKey: .message)
        title = try c.decodeIfPresent(String.self, forKey: .title)
        priority = try c.decodeIfPresent(Int.self, forKey: .priority) ?? 3
        tags = try c.decodeIfPresent([String].self, forKey: .tags)
        click = try c.decodeIfPresent(String.self, forKey: .click)
        icon = try c.decodeIfPresent(String.self, forKey: .icon)
        contentType = try c.decodeIfPresent(String.self, forKey: .contentType)
        attachment = try c.decodeIfPresent(NtfyAttachment.self, forKey: .attachment)
        actions = try c.decodeIfPresent([NtfyAction].self, forKey: .actions)
        serverUrl = try c.decodeIfPresent(String.self, forKey: .serverUrl) ?? ""
    }

    // MARK: - Display helpers

    var timestamp: Date { Date(timeIntervalSince1970: TimeInterval(time)) }

    var timeDisplay: String {
        NtfyMessage.timeFormatter.string(from: timestamp)
    }

    var displayTitle: String {
        if let t = title, !t.trimmingCharacters(in: .whitespaces).isEmpty { return t }
        return topic
    }

    var displayBody: String { message ?? "" }

    var priorityLabel: String {
        switch priority {
        case 1: return String(localized: "Min")
        case 2: return String(localized: "Low")
        case 4: return String(localized: "High")
        case 5: return String(localized: "Max")
        default: return String(localized: "Default")
        }
    }

    /// True for priorities that warrant emphasis in the UI / urgent notifications.
    var isHighPriority: Bool { priority >= 4 }

    var hasTags: Bool { (tags?.isEmpty == false) }

    /// Tags that are emoji shortcodes, as glyphs (ntfy shows these before the title).
    var emojiTags: [String] {
        (tags ?? []).compactMap { EmojiShortcodes.map[$0.lowercased()] }
    }

    /// Tags that aren't emoji shortcodes (ntfy lists these under the message).
    var textTags: [String] {
        (tags ?? []).filter { EmojiShortcodes.map[$0.lowercased()] == nil }
    }

    var hasClick: Bool { !(click ?? "").trimmingCharacters(in: .whitespaces).isEmpty }

    var clickURL: URL? {
        guard let click, let url = URL(string: click), url.scheme != nil else { return nil }
        return url
    }

    /// True when the body should be rendered as Markdown.
    var isMarkdown: Bool {
        (contentType ?? "").range(of: "markdown", options: .caseInsensitive) != nil
    }

    var hasAttachment: Bool {
        guard let a = attachment else { return false }
        return !((a.url ?? "").trimmingCharacters(in: .whitespaces).isEmpty)
    }

    var attachmentURL: URL? {
        guard let s = attachment?.url, let url = URL(string: s), url.scheme != nil else { return nil }
        return url
    }

    /// True when the attachment is an image we can preview inline.
    var hasImageAttachment: Bool {
        guard hasAttachment, let a = attachment else { return false }
        if (a.type ?? "").lowercased().hasPrefix("image/") { return true }
        return NtfyMessage.looksLikeImage(a.name) || NtfyMessage.looksLikeImage(a.url)
    }

    var hasNonImageAttachment: Bool { hasAttachment && !hasImageAttachment }

    var attachmentLabel: String {
        guard let a = attachment else { return "" }
        let n = (a.name ?? "").trimmingCharacters(in: .whitespaces)
        return n.isEmpty ? "attachment" : n
    }

    var iconURL: URL? {
        guard let icon, let url = URL(string: icon), url.scheme != nil else { return nil }
        return url
    }

    var hasIcon: Bool { iconURL != nil }

    var hasActions: Bool { (actions?.isEmpty == false) }

    private static func looksLikeImage(_ s: String?) -> Bool {
        guard let s = s?.lowercased(), !s.isEmpty else { return false }
        return [".png", ".jpg", ".jpeg", ".gif", ".webp", ".bmp", ".heic", ".tiff"].contains { s.hasSuffix($0) }
    }

    /// Leading emoji glyphs for tags that are emoji shortcodes, to prefix a
    /// title the way the ntfy clients do.
    func emojiPrefix() -> String {
        let glyphs = emojiTags.joined()
        return glyphs.isEmpty ? "" : glyphs + " "
    }

    /// The body as plain text: Markdown syntax removed when the message is Markdown.
    var plainBody: String {
        let body = displayBody
        guard isMarkdown,
              let attributed = try? AttributedString(
                markdown: body,
                options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) else { return body }
        return String(attributed.characters)
            .replacingOccurrences(of: #"(?m)^\s{0,3}#{1,6}\s+"#, with: "", options: .regularExpression)
    }

    /// "1.2 MB" style size of the attachment, if the server reported one.
    var attachmentSizeDisplay: String? {
        guard let size = attachment?.size, size > 0 else { return nil }
        return ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }

    /// When the attached file expires on the server, if known.
    var attachmentExpiry: Date? {
        guard let e = attachment?.expires, e > 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(e))
    }

    /// True when the attached file has already been deleted from the server.
    var attachmentExpired: Bool {
        guard let expiry = attachmentExpiry else { return false }
        return expiry < Date()
    }

    /// The attachment's general kind, from its MIME type or file extension.
    var attachmentKind: AttachmentKind {
        guard hasAttachment else { return .none }
        if hasImageAttachment { return .image }
        let type = (attachment?.type ?? "").lowercased()
        let name = (attachment?.name ?? attachment?.url ?? "").lowercased()
        func ext(_ list: [String]) -> Bool { list.contains { name.hasSuffix("." + $0) } }
        if type.hasPrefix("video/") || ext(["mp4", "mov", "m4v", "webm"]) { return .video }
        if type.hasPrefix("audio/") || ext(["mp3", "m4a", "wav", "aac", "ogg", "flac"]) { return .audio }
        if type == "application/pdf" || ext(["pdf"]) { return .pdf }
        if type.contains("zip") || type.contains("compressed") || ext(["zip", "gz", "tar", "7z", "rar"]) { return .archive }
        if type.hasPrefix("text/") || ext(["txt", "log", "csv", "json", "md", "xml", "yaml", "yml"]) { return .text }
        return .file
    }

    enum AttachmentKind {
        case none, image, video, audio, pdf, archive, text, file

        var systemImage: String {
            switch self {
            case .image: return "photo"
            case .video: return "film"
            case .audio: return "waveform"
            case .pdf: return "doc.richtext"
            case .archive: return "doc.zipper"
            case .text: return "doc.text"
            case .file, .none: return "doc"
            }
        }
    }

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MMM d, HH:mm"
        return f
    }()
}
