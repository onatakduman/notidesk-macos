import SwiftUI

/// A message body: Markdown (block level: headings, lists, quotes, code blocks,
/// rules and images, plus inline styles) when the message is Markdown,
/// otherwise plain text. Bare URLs become clickable links in both cases.
struct MessageText: View {
    let text: String
    let markdown: Bool

    var body: some View {
        content.environment(\.openURL, OpenURLAction { url in
            MessageLinks.open(url) ? .handled : .discarded
        })
    }

    @ViewBuilder
    private var content: some View {
        if markdown {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(MarkdownBlock.parse(text).enumerated()), id: \.offset) { _, block in
                    blockView(block)
                }
            }
            .textSelection(.enabled)
        } else {
            Text(Self.linkified(AttributedString(text)))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private func blockView(_ block: MarkdownBlock) -> some View {
        switch block {
        case .paragraph(let s):
            Text(Self.inline(s)).fixedSize(horizontal: false, vertical: true)
        case .heading(let level, let s):
            Text(Self.inline(s))
                .font(level <= 1 ? .title2.bold() : level == 2 ? .title3.bold() : .headline)
                .padding(.top, 2)
        case .bullet(let s, let indent):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("•").foregroundStyle(.secondary)
                Text(Self.inline(s)).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.leading, CGFloat(indent) * 14)
        case .numbered(let n, let s, let indent):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(n).").foregroundStyle(.secondary).monospacedDigit()
                Text(Self.inline(s)).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.leading, CGFloat(indent) * 14)
        case .quote(let s):
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 1.5).fill(.tertiary).frame(width: 3)
                Text(Self.inline(s)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .code(let s):
            ScrollView(.horizontal, showsIndicators: false) {
                Text(s).font(.system(.callout, design: .monospaced))
                    .padding(8)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
        case .rule:
            Divider()
        case .image(let alt, let url):
            AsyncImage(url: url) { image in
                image.resizable().scaledToFit()
            } placeholder: {
                Label(alt.isEmpty ? url.lastPathComponent : alt, systemImage: "photo")
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: 420, maxHeight: 300, alignment: .leading)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .onTapGesture { MessageLinks.open(url) }
        }
    }

    /// Inline Markdown (bold, italic, code, links) with bare URLs linked.
    static func inline(_ s: String) -> AttributedString {
        let parsed = (try? AttributedString(
            markdown: s,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s)
        return linkified(parsed)
    }

    private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    /// Adds link attributes to bare URLs that aren't links yet, and removes links that
    /// may not be opened (message content is untrusted).
    static func linkified(_ input: AttributedString) -> AttributedString {
        var result = input
        for run in input.runs {
            if let link = run.link, !MessageLinks.isSafe(link) { result[run.range].link = nil }
        }
        let plain = String(input.characters)
        guard let detector, !plain.isEmpty else { return result }
        let ns = plain as NSString
        for match in detector.matches(in: plain, range: NSRange(location: 0, length: ns.length)) {
            guard let url = match.url, MessageLinks.isSafe(url), let range = Range(match.range, in: plain),
                  let lower = AttributedString.Index(range.lowerBound, within: result),
                  let upper = AttributedString.Index(range.upperBound, within: result) else { continue }
            if result[lower..<upper].link == nil {
                result[lower..<upper].link = url
            }
        }
        return result
    }
}

/// A block of a Markdown document, parsed line by line. Covers what ntfy's
/// Markdown messages use; tables and HTML are shown as plain text.
enum MarkdownBlock {
    case paragraph(String)
    case heading(Int, String)
    case bullet(String, indent: Int)
    case numbered(Int, String, indent: Int)
    case quote(String)
    case code(String)
    case rule
    case image(alt: String, url: URL)

    static func parse(_ text: String) -> [MarkdownBlock] {
        var blocks: [MarkdownBlock] = []
        var paragraph: [String] = []
        var quote: [String] = []
        var code: [String]?

        func flushParagraph() {
            if !paragraph.isEmpty { blocks.append(.paragraph(paragraph.joined(separator: "\n"))) }
            paragraph = []
        }
        func flushQuote() {
            if !quote.isEmpty { blocks.append(.quote(quote.joined(separator: "\n"))) }
            quote = []
        }

        for raw in text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            let line = raw
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.hasPrefix("```") {
                if let current = code {
                    blocks.append(.code(current.joined(separator: "\n")))
                    code = nil
                } else {
                    flushParagraph(); flushQuote()
                    code = []
                }
                continue
            }
            if code != nil { code!.append(line); continue }

            if trimmed.isEmpty { flushParagraph(); flushQuote(); continue }

            if trimmed.hasPrefix(">") {
                flushParagraph()
                quote.append(String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces))
                continue
            }
            flushQuote()

            let indent = (line.prefix { $0 == " " || $0 == "\t" }.count) / 2

            if let m = captures(#"^(#{1,6})\s+(.*)$"#, trimmed) {
                flushParagraph()
                blocks.append(.heading(m[0]?.count ?? 1, m[1] ?? ""))
            } else if trimmed.range(of: #"^([-*_])(\s*\1){2,}$"#, options: .regularExpression) != nil {
                flushParagraph()
                blocks.append(.rule)
            } else if let m = captures(#"^!\[(.*)\]\((\S+?)(?:\s+".*")?\)$"#, trimmed),
                      let url = MessageLinks.webURL(m[1]) {
                flushParagraph()
                blocks.append(.image(alt: m[0] ?? "", url: url))
            } else if let m = captures(#"^[-*+]\s+(?:\[([ xX])\]\s+)?(.*)$"#, trimmed) {
                flushParagraph()
                var item = m[1] ?? ""
                if let box = m[0] { item = (box == " " ? "☐ " : "☑︎ ") + item }
                blocks.append(.bullet(item, indent: indent))
            } else if let m = captures(#"^(\d+)[.)]\s+(.*)$"#, trimmed) {
                flushParagraph()
                blocks.append(.numbered(Int(m[0] ?? "") ?? 1, m[1] ?? "", indent: indent))
            } else {
                paragraph.append(trimmed)
            }
        }
        if let code { blocks.append(.code(code.joined(separator: "\n"))) }
        flushParagraph(); flushQuote()
        return blocks
    }

    /// The capture groups of a whole-line regex match (nil for groups that didn't take part).
    private static func captures(_ pattern: String, _ line: String) -> [String?]? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) else { return nil }
        return (1..<match.numberOfRanges).map { i in
            Range(match.range(at: i), in: line).map { String(line[$0]) }
        }
    }
}
