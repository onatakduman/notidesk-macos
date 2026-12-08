import AppKit
import SwiftUI

/// The menu bar icon. With unread messages it gets a small red dot, like the
/// badge on the Dock icon. The image draws itself at display time so the
/// glyph follows the menu bar's light or dark appearance even though it is
/// not a template image (a template image can't keep the dot red).
enum MenuBarIcon {
    @MainActor private static var cache: [Bool: NSImage] = [:]

    @MainActor
    static func image(unread: Bool) -> NSImage {
        if let cached = cache[unread] { return cached }
        let base = NSImage(named: "MenuBarIcon") ?? NSImage()
        let size = base.size == .zero ? NSSize(width: 18, height: 18) : base.size
        let image: NSImage
        if unread {
            image = NSImage(size: size, flipped: false) { rect in
                // Glyph, tinted with the menu bar's text colour.
                base.draw(in: rect)
                NSColor.labelColor.set()
                rect.fill(using: .sourceAtop)

                // Clear a ring around the dot, then draw the dot.
                let d = rect.width * 0.42
                let dot = NSRect(x: rect.maxX - d, y: rect.maxY - d, width: d, height: d)
                if let ctx = NSGraphicsContext.current {
                    ctx.compositingOperation = .clear
                    NSBezierPath(ovalIn: dot.insetBy(dx: -1.5, dy: -1.5)).fill()
                    ctx.compositingOperation = .sourceOver
                }
                NSColor.systemRed.setFill()
                NSBezierPath(ovalIn: dot).fill()
                return true
            }
            image.isTemplate = false
        } else {
            image = base
            image.isTemplate = true
        }
        image.accessibilityDescription = unread ? String(localized: "Notidesk, unread messages") : "Notidesk"
        cache[unread] = image
        return image
    }
}
