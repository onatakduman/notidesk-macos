import SwiftUI
import UniformTypeIdentifiers

/// One message card: title with emoji tags and priority, Markdown or plain body,
/// text tags, the attachment (image preview or file card), the click link and
/// action buttons. Mirrors what the ntfy web app shows.
struct MessageRowView: View {
    @Environment(AppState.self) private var app
    let message: NtfyMessage
    /// Show which topic the message came from (the "All notifications" feed).
    let showTopic: Bool

    @State private var hovering = false
    @State private var actionError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            if !message.displayBody.isEmpty {
                MessageText(text: message.displayBody, markdown: message.isMarkdown)
            }
            if !message.textTags.isEmpty { tagChips }
            if message.hasAttachment { AttachmentView(message: message) }
            if message.hasClick, let url = message.clickURL { clickLink(url) }
            actionButtons
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(NSColor.controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(message.priority >= 4 ? Brand.priorityColor(message.priority).opacity(0.55)
                                                    : Color.primary.opacity(0.06), lineWidth: 1)
        )
        .overlay(alignment: .topTrailing) { if hovering { hoverActions } }
        .onHover { hovering = $0 }
        .contextMenu { contextItems }
    }

    // MARK: - Parts

    private var header: some View {
        HStack(alignment: .center, spacing: 8) {
            if let icon = message.iconURL {
                MessageIcon(url: icon, authorization: app.manager.authorization(for: icon, of: message))
                    .frame(width: 24, height: 24)
                    .clipShape(RoundedRectangle(cornerRadius: 5))
            }
            VStack(alignment: .leading, spacing: 1) {
                if showTopic {
                    HStack(spacing: 5) {
                        if let sub = topicSubscription {
                            TopicAvatar(sub, size: 15)
                        }
                        Text(topicLabel).font(.caption).fontWeight(.medium)
                            .foregroundStyle(topicSubscription.map(Brand.topicColor) ?? Brand.teal)
                    }
                }
                if hasTitle || !message.emojiTags.isEmpty {
                    Text(message.emojiPrefix() + (hasTitle ? message.title! : ""))
                        .font(.headline)
                        .textSelection(.enabled)
                }
            }
            Spacer(minLength: 8)
            PriorityBadge(priority: message.priority)
            Text(message.timestamp, format: Self.timeStyle(for: message.timestamp))
                .font(.caption).foregroundStyle(.secondary)
                .help(message.timestamp.formatted(date: .complete, time: .standard))
        }
    }

    private var hasTitle: Bool {
        !(message.title ?? "").trimmingCharacters(in: .whitespaces).isEmpty
    }

    private var topicSubscription: Subscription? {
        app.manager.subscriptions.first {
            $0.topic == message.topic && ServerCredential.sameServer($0.serverUrl, message.serverUrl)
        }
    }

    private var topicLabel: String { topicSubscription?.displayLabel ?? message.topic }

    private var tagChips: some View {
        FlowLayout(spacing: 6) {
            ForEach(message.textTags, id: \.self) { tag in
                Text(tag)
                    .font(.caption)
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(Color.primary.opacity(0.08), in: Capsule())
            }
        }
    }

    private func clickLink(_ url: URL) -> some View {
        Button {
            MessageLinks.open(url)
        } label: {
            Label(url.host ?? url.absoluteString, systemImage: "arrow.up.right.square")
                .lineLimit(1)
        }
        .buttonStyle(.link)
        .help(url.absoluteString)
    }

    @ViewBuilder
    private var actionButtons: some View {
        let actions = (message.actions ?? []).filter(ActionRunner.isActionable)
        if !actions.isEmpty {
            HStack(spacing: 8) {
                ForEach(Array(actions.enumerated()), id: \.offset) { _, action in
                    Button(ActionRunner.label(for: action)) { run(action) }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help(ActionRunner.help(for: action))
                }
            }
            if let actionError {
                Text(actionError).font(.caption).foregroundStyle(.red)
            }
        }
    }

    private func run(_ action: NtfyAction) {
        actionError = nil
        Task {
            if let reason = await app.run(action, of: message) {
                actionError = String(localized: "\(ActionRunner.label(for: action)) failed: \(reason)")
            }
        }
    }

    private var hoverActions: some View {
        HStack(spacing: 2) {
            Button { copyBody() } label: { Label("Copy Message", systemImage: "doc.on.doc").labelStyle(.iconOnly) }
                .help("Copy message")
            Button { app.manager.deleteMessages([message]) } label: { Label("Delete", systemImage: "trash").labelStyle(.iconOnly) }
                .help("Delete message")
        }
        .buttonStyle(.borderless)
        .padding(4)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
        .padding(6)
    }

    @ViewBuilder
    private var contextItems: some View {
        Button("Copy Message") { copyBody() }
        if hasTitle {
            Button("Copy Title") { copy(message.title ?? "") }
        }
        if let url = message.clickURL {
            Button("Open Link") { MessageLinks.open(url) }
            Button("Copy Link") { copy(url.absoluteString) }
        }
        if let url = message.attachmentURL {
            Button("Open Attachment") { MessageLinks.open(url) }
        }
        Divider()
        Button("Delete", role: .destructive) { app.manager.deleteMessages([message]) }
    }

    private func copyBody() { copy(message.displayBody.isEmpty ? message.displayTitle : message.displayBody) }

    private func copy(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
    }

    /// Time only for today's messages, date and time otherwise.
    private static func timeStyle(for date: Date) -> Date.FormatStyle {
        Calendar.current.isDateInToday(date)
            ? .dateTime.hour().minute()
            : .dateTime.month(.abbreviated).day().hour().minute()
    }
}

/// The message's icon. One on the message's own protected server is loaded with its
/// credentials, which `AsyncImage` can't send.
private struct MessageIcon: View {
    let url: URL
    let authorization: String?
    @State private var image: NSImage?

    private static let cache: NSCache<NSURL, NSImage> = {
        let cache = NSCache<NSURL, NSImage>()
        cache.countLimit = 32
        return cache
    }()

    var body: some View {
        if let authorization {
            Group {
                if let image {
                    Image(nsImage: image).resizable().scaledToFill()
                } else {
                    placeholder
                }
            }
            .task(id: url) { image = await Self.load(url, authorization) }
        } else {
            AsyncImage(url: url) { image in
                image.resizable().scaledToFill()
            } placeholder: { placeholder }
        }
    }

    private var placeholder: some View { Color.secondary.opacity(0.15) }

    private static func load(_ url: URL, _ authorization: String) async -> NSImage? {
        if let cached = cache.object(forKey: url as NSURL) { return cached }
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.setValue(authorization, forHTTPHeaderField: "Authorization")
        guard let (data, response) = try? await URLSession.shared.data(for: request, delegate: RedirectGuard.shared),
              let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let image = NSImage(data: data) else { return nil }
        cache.setObject(image, forKey: url as NSURL)
        return image
    }
}

/// ntfy priority indicator: nothing for default, an arrow for min/low,
/// exclamation marks for high/max.
private struct PriorityBadge: View {
    let priority: Int

    var body: some View {
        switch priority {
        case 1, 2:
            Image(systemName: "arrow.down")
                .font(.caption.bold()).foregroundStyle(.secondary)
                .help(priority == 1 ? "Min priority" : "Low priority")
        case 4:
            Label("High", systemImage: "exclamationmark")
                .labelStyle(.titleAndIcon)
                .font(.caption2.weight(.semibold))
                .padding(.horizontal, 6).padding(.vertical, 2)
                .foregroundStyle(Brand.amber)
                .background(Brand.amber.opacity(0.15), in: Capsule())
        case 5:
            Label("Max", systemImage: "exclamationmark.2")
                .labelStyle(.titleAndIcon)
                .font(.caption2.weight(.semibold))
                .padding(.horizontal, 6).padding(.vertical, 2)
                .foregroundStyle(Brand.red)
                .background(Brand.red.opacity(0.15), in: Capsule())
        default:
            EmptyView()
        }
    }
}

/// The message's attachment: an inline preview for images, a file card otherwise.
private struct AttachmentView: View {
    @Environment(AppState.self) private var app
    let message: NtfyMessage
    @State private var saving = false
    @State private var saveError: String?
    @State private var preview: NSImage?
    @State private var previewFailed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if message.attachmentKind == .image, !message.attachmentExpired, !previewFailed,
               let url = message.attachmentURL {
                Group {
                    if let preview {
                        // Never enlarge past the image's own size (small icons stay sharp).
                        let size = fittedSize(preview.size)
                        Image(nsImage: preview).resizable().interpolation(.high)
                            .frame(width: size.width, height: size.height)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .onTapGesture { MessageLinks.open(url) }
                            .help("Open image")
                    } else {
                        ProgressView().frame(width: 120, height: 80)
                    }
                }
                .task(id: url) { await loadPreview(url) }
            } else {
                fileCard
            }
            if let saveError {
                Text(saveError).font(.caption).foregroundStyle(.red)
            }
        }
    }

    private var fileCard: some View {
        HStack(spacing: 10) {
            Image(systemName: message.attachmentKind.systemImage)
                .font(.title2)
                .foregroundStyle(Brand.teal)
                .frame(width: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(message.attachmentLabel).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                Text(details).font(.caption).foregroundStyle(message.attachmentExpired ? .red : .secondary)
            }
            Spacer(minLength: 8)
            if !message.attachmentExpired, let url = message.attachmentURL {
                Button("Open") { MessageLinks.open(url) }
                    .controlSize(.small)
                Button {
                    save(url)
                } label: {
                    if saving { ProgressView().controlSize(.mini) } else { Text("Save…") }
                }
                .controlSize(.small)
                .disabled(saving)
            }
        }
        .padding(10)
        .frame(maxWidth: 460, alignment: .leading)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
    }

    private var details: String {
        var parts: [String] = []
        if let size = message.attachmentSizeDisplay { parts.append(size) }
        if let expiry = message.attachmentExpiry {
            parts.append(message.attachmentExpired
                         ? String(localized: "Expired")
                         : String(localized: "Available until \(expiry.formatted(date: .abbreviated, time: .shortened))"))
        }
        if parts.isEmpty, let host = message.attachmentURL?.host { parts.append(host) }
        return parts.joined(separator: " · ")
    }

    private func fittedSize(_ size: CGSize) -> CGSize {
        guard size.width > 0, size.height > 0 else { return CGSize(width: 120, height: 80) }
        let scale = min(1, 420 / size.width, 320 / size.height)
        return CGSize(width: size.width * scale, height: size.height * scale)
    }

    private func request(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: 30)
        if let auth = app.manager.authorization(for: url, of: message) { request.setValue(auth, forHTTPHeaderField: "Authorization") }
        return request
    }

    private func loadPreview(_ url: URL) async {
        do {
            let (data, response) = try await URLSession.shared.data(for: request(url), delegate: RedirectGuard.shared)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                throw URLError(.badServerResponse)
            }
            guard let image = NSImage(data: data) else { throw URLError(.cannotDecodeContentData) }
            preview = image
        } catch {
            if !Task.isCancelled { previewFailed = true }
        }
    }

    private func save(_ url: URL) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = message.attachmentLabel
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let destination = panel.url else { return }
        saving = true
        saveError = nil
        Task {
            do {
                let (temp, response) = try await URLSession.shared.download(for: request(url), delegate: RedirectGuard.shared)
                if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                    throw URLError(.badServerResponse)
                }
                if FileManager.default.fileExists(atPath: destination.path) {
                    // Swaps the files, so the old one survives if this fails.
                    _ = try FileManager.default.replaceItemAt(destination, withItemAt: temp)
                } else {
                    try FileManager.default.moveItem(at: temp, to: destination)
                }
            } catch {
                Log.error("Saving an attachment failed", error)
                saveError = String(localized: "Couldn't save the file: \(error.localizedDescription)")
            }
            saving = false
        }
    }
}

/// Lays children out left to right, wrapping to new lines (tag chips).
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, width: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > maxWidth {
                x = 0; y += rowHeight + spacing; rowHeight = 0
            }
            x += size.width + spacing
            width = max(width, x - spacing)
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: width, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                x = bounds.minX; y += rowHeight + spacing; rowHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
