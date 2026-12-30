import SwiftUI

/// Getting one file to publish: dropped on the window, or chosen in the Open panel.
enum FileDrop {
    struct Problem: LocalizedError {
        let errorDescription: String?
    }

    /// The dropped file, or why it can't be sent. ntfy takes one attachment per message, and
    /// no folders (which includes packages such as apps and some documents).
    static func file(from urls: [URL]) throws -> URL {
        guard urls.count <= 1 else {
            throw Problem(errorDescription: String(localized: "A message can have one file. Drop one file at a time."))
        }
        guard let url = urls.first, url.isFileURL, !isFolder(url) else {
            throw Problem(errorDescription: String(localized: "This can't be attached. Drop a file, not a folder."))
        }
        return url
    }

    private static func isFolder(_ url: URL) -> Bool {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        return (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
    }
}

extension View {
    /// Accepts a dropped file, with an outline while one is held over the view.
    func fileDrop(_ action: @escaping (Result<URL, Error>) -> Void) -> some View {
        modifier(FileDropModifier(action: action))
    }
}

private struct FileDropModifier: ViewModifier {
    let action: (Result<URL, Error>) -> Void
    @State private var isTargeted = false

    func body(content: Content) -> some View {
        content
            .dropDestination(for: URL.self) { urls, _ in
                let result = Result { try FileDrop.file(from: urls) }
                action(result)
                return (try? result.get()) != nil
            } isTargeted: { isTargeted = $0 }
            .overlay {
                if isTargeted {
                    RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(Brand.teal, style: StrokeStyle(lineWidth: 3, dash: [8, 5]))
                        .padding(6)
                        .allowsHitTesting(false)
                }
            }
    }
}
