import SwiftUI

enum PocketPalette {
    static let ink = Color(red: 0.10, green: 0.15, blue: 0.20)
    static let muted = Color(red: 0.43, green: 0.49, blue: 0.54)
    static let accent = Color(red: 0.11, green: 0.48, blue: 0.39)
    static let canvas = Color(red: 0.965, green: 0.973, blue: 0.965)
    static let card = Color.white
    static let line = Color(red: 0.88, green: 0.91, blue: 0.89)
    static let amber = Color(red: 0.75, green: 0.43, blue: 0.10)
    static let violet = Color(red: 0.39, green: 0.33, blue: 0.68)
}

extension AgentStatus {
    var color: Color {
        switch self {
        case .needsYou: return PocketPalette.amber
        case .running: return PocketPalette.accent
        case .completed: return Color(red: 0.31, green: 0.48, blue: 0.38)
        case .idle: return PocketPalette.muted
        case .unknown: return PocketPalette.muted.opacity(0.82)
        }
    }

    var symbol: String {
        switch self {
        case .needsYou: return "hand.raised.fill"
        case .running: return "circle.dotted"
        case .completed: return "checkmark.circle.fill"
        case .idle: return "pause.circle"
        case .unknown: return "questionmark.circle"
        }
    }
}
