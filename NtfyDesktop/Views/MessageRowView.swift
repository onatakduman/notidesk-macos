import SwiftUI

struct MessageRowView: View {
    @Environment(AppState.self) private var app
    let message: NtfyMessage
    /// Show the topic line (used in the "All notifications" feed).
    let showTopic: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            header
            body(of: message)
            if message.hasTags {
                Text(message.tagsDisplay).font(.callout).foregroundStyle(.secondary)
            }
            attachments
            actions
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(NSColor.controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(message.isHighPriority ? Brand.priorityColor(message.priority).opacity(0.5) : Color.clear,
                        lineWidth: 1)
        )
        .contextMenu {
            if message.hasClick, let url = message.clickURL {
                Button("Open link") { NSWorkspace.shared.open(url) }
            }
            Button("Copy message") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(message.displayBody, forType: .string)
            }
            Button("Delete", role: .destructive) { app.manager.deleteMessage(message) }
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if let icon = message.iconURL {
                AsyncImage(url: icon) { image in
                    image.resizable().scaledToFill()
                } placeholder: { Color.secondary.opacity(0.15) }
                .frame(width: 22, height: 22)
                .clipShape(Circle())
            }
            Text(message.displayTitle).font(.headline)
            if message.priority != 3 {
                Text(message.priorityLabel)
                    .font(.caption2).fontWeight(.semibold)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Brand.priorityColor(message.priority).opacity(0.18), in: Capsule())
                    .foregroundStyle(Brand.priorityColor(message.priority))
            }
            Spacer()
            Text(message.timeDisplay).font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func body(of message: NtfyMessage) -> some View {
        if showTopic {
            Text(message.topic).font(.caption).foregroundStyle(Brand.teal)
        }
        if !message.displayBody.isEmpty {
            if message.isMarkdown, let attributed = try? AttributedString(
                markdown: message.displayBody,
                options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) {
                Text(attributed).textSelection(.enabled)
            } else {
                Text(message.displayBody).textSelection(.enabled)
            }
        }
        if message.hasClick, let url = message.clickURL {
            Link(destination: url) {
                Label(url.absoluteString, systemImage: "link").font(.callout).lineLimit(1)
            }
        }
    }

    @ViewBuilder
    private var attachments: some View {
        if message.hasImageAttachment, let url = message.attachmentURL {
            AsyncImage(url: url) { image in
                image.resizable().scaledToFit()
            } placeholder: {
                ProgressView().frame(maxWidth: .infinity, minHeight: 80)
            }
            .frame(maxWidth: 360, maxHeight: 260)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .onTapGesture { NSWorkspace.shared.open(url) }
        } else if message.hasNonImageAttachment, let url = message.attachmentURL {
            Link(destination: url) {
                Label(message.attachmentLabel, systemImage: "paperclip").font(.callout)
            }
        }
    }

    @ViewBuilder
    private var actions: some View {
        if message.hasActions, let actions = message.actions {
            HStack(spacing: 8) {
                ForEach(Array(actions.enumerated()), id: \.offset) { _, action in
                    if ActionRunner.isActionable(action) {
                        Button(action.label ?? "Open") { ActionRunner.run(action) }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                }
            }
        }
    }
}
