import Foundation

/// Message search: every typed word must appear somewhere in the title, body, tags or
/// topic name (or its display name), ignoring case and accents ("ozet" finds "Özet",
/// "isik" finds "ışık").
enum MessageSearch {
    static func terms(_ query: String) -> [String] {
        query.split(whereSeparator: \.isWhitespace).map { fold(String($0)) }.filter { !$0.isEmpty }
    }

    static func matches(_ message: NtfyMessage, terms: [String], topicLabel: String?) -> Bool {
        let haystack = fold([message.title ?? "", message.message ?? "",
                             (message.tags ?? []).joined(separator: " "),
                             message.topic, topicLabel ?? ""].joined(separator: "\n"))
        return terms.allSatisfy { haystack.range(of: $0, options: .literal) != nil }
    }

    /// Lower-cases and strips accents; also folds Turkish dotless/dotted i.
    static func fold(_ text: String) -> String {
        // Diacritic folding handles İ, but ı is a letter of its own, not an accented i.
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .replacingOccurrences(of: "ı", with: "i")
    }
}
