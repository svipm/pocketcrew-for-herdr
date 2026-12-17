import SwiftUI
import UIKit

enum PocketPalette {
    static let ink = dynamic(
        light: UIColor(red: 0.10, green: 0.15, blue: 0.20, alpha: 1.0),
        dark: UIColor(red: 0.93, green: 0.96, blue: 0.95, alpha: 1.0)
    )
    static let muted = dynamic(
        light: UIColor(red: 0.43, green: 0.49, blue: 0.54, alpha: 1.0),
        dark: UIColor(red: 0.60, green: 0.67, blue: 0.65, alpha: 1.0)
    )
    static let accent = dynamic(
        light: UIColor(red: 0.11, green: 0.48, blue: 0.39, alpha: 1.0),
        dark: UIColor(red: 0.21, green: 0.76, blue: 0.61, alpha: 1.0)
    )
    static let canvas = dynamic(
        light: UIColor(red: 0.965, green: 0.973, blue: 0.965, alpha: 1.0),
        dark: UIColor(red: 0.055, green: 0.075, blue: 0.072, alpha: 1.0)
    )
    static let card = dynamic(
        light: UIColor(red: 1.00, green: 1.00, blue: 1.00, alpha: 1.0),
        dark: UIColor(red: 0.102, green: 0.133, blue: 0.127, alpha: 1.0)
    )
    static let line = dynamic(
        light: UIColor(red: 0.88, green: 0.91, blue: 0.89, alpha: 1.0),
        dark: UIColor(red: 0.18, green: 0.23, blue: 0.22, alpha: 1.0)
    )
    static let amber = dynamic(
        light: UIColor(red: 0.75, green: 0.43, blue: 0.10, alpha: 1.0),
        dark: UIColor(red: 0.94, green: 0.64, blue: 0.28, alpha: 1.0)
    )
    static let violet = dynamic(
        light: UIColor(red: 0.39, green: 0.33, blue: 0.68, alpha: 1.0),
        dark: UIColor(red: 0.64, green: 0.58, blue: 0.95, alpha: 1.0)
    )

    static let surface = dynamic(
        light: UIColor(red: 0.935, green: 0.950, blue: 0.941, alpha: 1.0),
        dark: UIColor(red: 0.082, green: 0.108, blue: 0.103, alpha: 1.0)
    )
    static let elevatedCard = dynamic(
        light: UIColor(red: 1.00, green: 1.00, blue: 1.00, alpha: 1.0),
        dark: UIColor(red: 0.135, green: 0.176, blue: 0.168, alpha: 1.0)
    )
    static let terminalBackground = dynamic(
        light: UIColor(red: 0.067, green: 0.094, blue: 0.110, alpha: 1.0),
        dark: UIColor(red: 0.043, green: 0.063, blue: 0.075, alpha: 1.0)
    )
    static let terminalForeground = dynamic(
        light: UIColor(red: 0.906, green: 0.933, blue: 0.949, alpha: 1.0),
        dark: UIColor(red: 0.925, green: 0.953, blue: 0.969, alpha: 1.0)
    )
    static let danger = dynamic(
        light: UIColor(red: 0.78, green: 0.22, blue: 0.22, alpha: 1.0),
        dark: UIColor(red: 0.95, green: 0.42, blue: 0.42, alpha: 1.0)
    )
    static let success = dynamic(
        light: UIColor(red: 0.19, green: 0.54, blue: 0.38, alpha: 1.0),
        dark: UIColor(red: 0.26, green: 0.78, blue: 0.55, alpha: 1.0)
    )

    private static func dynamic(light: UIColor, dark: UIColor) -> Color {
        Color(uiColor: UIColor { trait in
            trait.userInterfaceStyle == .dark ? dark : light
        })
    }
}

extension AgentStatus {
    var color: Color {
        switch self {
        case .needsYou: return PocketPalette.amber
        case .running: return PocketPalette.accent
        case .completed: return PocketPalette.success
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
