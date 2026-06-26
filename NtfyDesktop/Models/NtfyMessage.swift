import Foundation

/// A file attached to a message (uploaded to ntfy or linked by URL).
struct NtfyAttachment: Codable, Hashable {
    var name: String?
    var url: String?
    var type: String?
    var size: Int64?
}

/// An action button attached to a message (view/http/broadcast).
struct NtfyAction: Codable, Hashable {
    var id: String?
    var action: String?
    var label: String?
    var url: String?
    var method: String?
    var body: String?
    var clear: Bool?
}

/// A message object as delivered by the ntfy streaming JSON endpoint
/// (`<server>/<topic>/json`), one JSON object per line.
/// See https://docs.ntfy.sh/subscribe/api/#json-message-format.
struct NtfyMessage: Codable, Identifiable, Hashable {
    var id: String = ""
    /// Message timestamp, unix seconds.
    var time: Int64 = 0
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
        case id, time, event, topic, message, title, priority, tags, click, icon
        case contentType = "content_type"
        case attachment, actions, serverUrl
    }

    init() {}

    // Tolerant decoding: the streaming payload omits most optional fields.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? ""
        time = try c.decodeIfPresent(Int64.self, forKey: .time) ?? 0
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
        case 1: return "Min"
        case 2: return "Low"
        case 4: return "High"
        case 5: return "Max"
        default: return "Default"
        }
    }

    /// True for priorities that warrant emphasis in the UI / urgent notifications.
    var isHighPriority: Bool { priority >= 4 }

    var hasTags: Bool { (tags?.isEmpty == false) }

    /// Tags rendered with known emoji shortcodes converted to glyphs.
    var tagsDisplay: String {
        guard let tags, !tags.isEmpty else { return "" }
        return tags.map { NtfyMessage.emojiMap[$0.lowercased()] ?? "#\($0)" }.joined(separator: " ")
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
        return [".png", ".jpg", ".jpeg", ".gif", ".webp", ".bmp"].contains { s.hasSuffix($0) }
    }

    /// Leading emoji glyphs for any tags that are emoji shortcodes, to prefix a
    /// notification title the way the ntfy clients do.
    func emojiPrefix() -> String {
        guard let tags else { return "" }
        let glyphs = tags.compactMap { NtfyMessage.emojiMap[$0.lowercased()] }.joined()
        return glyphs.isEmpty ? "" : glyphs + " "
    }

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MMM d, HH:mm"
        return f
    }()

    /// A small subset of the ntfy emoji shortcode set (the common ones).
    static let emojiMap: [String: String] = [
        "warning": "⚠️", "white_check_mark": "✅", "x": "❌", "rotating_light": "🚨",
        "fire": "🔥", "tada": "🎉", "heavy_check_mark": "✔️", "bell": "🔔",
        "no_bell": "🔕", "loudspeaker": "📢", "computer": "💻", "skull": "💀",
        "bug": "🐛", "lock": "🔒", "key": "🔑", "envelope": "✉️",
        "partying_face": "🥳", "+1": "👍", "-1": "👎", "heart": "❤️",
        "green_circle": "🟢", "red_circle": "🔴", "question": "❓", "information_source": "ℹ️",
    ]
}
