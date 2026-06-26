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
