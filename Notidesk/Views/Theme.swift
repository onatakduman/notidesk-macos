import SwiftUI

extension Color {
    init(hex: String) {
        var s = hex
        if s.hasPrefix("#") { s.removeFirst() }
        var value: UInt64 = 0
        Scanner(string: s).scanHexInt64(&value)
        let r = Double((value >> 16) & 0xFF) / 255
        let g = Double((value >> 8) & 0xFF) / 255
        let b = Double(value & 0xFF) / 255
        self = Color(red: r, green: g, blue: b)
    }
}

enum Brand {
    /// ntfy teal.
    static let teal = Color(hex: "#338574")
    static let green = Color(hex: "#33A474")
    static let amber = Color(hex: "#E59A3F")
    static let red = Color(hex: "#E5634D")

    static let avatarPalette = [
        "#E5634D", "#E59A3F", "#4F9D69", "#3F7FE5", "#8A5CD1",
        "#D14F9D", "#3FB6C2", "#C2A33F", "#6C7BD1", "#4FB07A",
    ]

    /// A stable colour derived from a topic name (ntfy-style coloured avatars).
    static func avatarColor(for topic: String) -> Color {
        guard !topic.isEmpty else { return green }
        var hash = 0
        for scalar in topic.unicodeScalars {
            hash = Int(scalar.value) &+ ((hash &<< 5) &- hash)
        }
        let n = avatarPalette.count
        let idx = ((hash % n) + n) % n
        return Color(hex: avatarPalette[idx])
    }

    static func statusColor(_ status: ConnectionStatus) -> Color {
        switch status {
        case .connected: return green
        case .connecting: return amber
        case .error: return red
        case .disconnected: return .gray
        }
    }

    static func priorityColor(_ priority: Int) -> Color {
        switch priority {
        case 5: return red
        case 4: return amber
        case 1, 2: return .gray
        default: return .secondary
        }
    }
}

extension Brand {
    /// Symbols offered for a topic's avatar.
    static let topicSymbols = [
        "bell.fill", "exclamationmark.triangle.fill", "server.rack", "externaldrive.fill",
        "cpu", "network", "lock.fill", "house.fill", "cart.fill", "envelope.fill",
        "calendar", "chart.bar.fill", "hammer.fill", "gearshape.fill", "bolt.fill",
        "leaf.fill", "heart.fill", "star.fill", "camera.fill", "doc.text.fill",
        "terminal.fill", "cloud.fill", "dollarsign.circle.fill", "person.fill",
    ]

    static func topicColor(_ sub: Subscription) -> Color {
        if let hex = sub.colorHex, !hex.isEmpty { return Color(hex: hex) }
        return avatarColor(for: sub.topic)
    }
}

/// A topic's rounded-square avatar: its symbol or first letter on its colour.
struct TopicAvatar: View {
    let label: String
    let symbol: String?
    let color: Color
    var size: CGFloat = 28

    init(_ sub: Subscription, size: CGFloat = 28) {
        self.label = sub.displayLabel
        self.symbol = sub.symbol
        self.color = Brand.topicColor(sub)
        self.size = size
    }

    init(label: String, symbol: String?, color: Color, size: CGFloat = 28) {
        self.label = label
        self.symbol = symbol
        self.color = color
        self.size = size
    }

    var body: some View {
        Group {
            if let symbol, !symbol.isEmpty {
                Image(systemName: symbol)
                    .font(.system(size: size * 0.48, weight: .semibold))
            } else {
                Text(label.first.map { String($0).uppercased() } ?? "#")
                    .font(.system(size: size * 0.5, weight: .semibold))
            }
        }
        .foregroundStyle(.white)
        .frame(width: size, height: size)
        .background(color, in: RoundedRectangle(cornerRadius: size * 0.25))
        .accessibilityHidden(true)
    }
}
