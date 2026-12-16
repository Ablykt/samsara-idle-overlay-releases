import AppKit
import SwiftUI

/// The colours a time rule can pick, each with light and dark pill pairs.
enum ColorChoice: String, Codable, CaseIterable, Identifiable {
    case yellow, orange, red, green, blue, purple, gray
    var id: String { rawValue }

    var label: String { rawValue.capitalized }

    /// (light fill, light text, dark fill, dark text)
    private var hexes: (UInt32, UInt32, UInt32, UInt32) {
        switch self {
        case .yellow: return (0xFFF4C2, 0x6B5200, 0x5C4A00, 0xFFE27A)
        case .orange: return (0xFFE5CC, 0x8A3D00, 0x7A3300, 0xFFC48A)
        case .red: return (0xFCEBEB, 0x791F1F, 0x791F1F, 0xF7C1C1)
        case .green: return (0xE3F5DC, 0x2D5F12, 0x27500A, 0xC0DD97)
        case .blue: return (0xE3EEFF, 0x0B3D91, 0x123F80, 0xCFE0FF)
        case .purple: return (0xEEEDFE, 0x3C3489, 0x3C3489, 0xCECBF6)
        case .gray: return (0xEDEDED, 0x3D3D3D, 0x444441, 0xE0E0E0)
        }
    }

    func pillFill(dark: Bool) -> NSColor { Self.rgb(dark ? hexes.2 : hexes.0) }
    func pillText(dark: Bool) -> NSColor { Self.rgb(dark ? hexes.3 : hexes.1) }

    /// Pill colours that follow light and dark mode, for the overlay.
    var pill: Color { Self.dynamic { pillFill(dark: $0) } }
    var pillTextColor: Color { Self.dynamic { pillText(dark: $0) } }

    /// Text colour for times in the menu.
    var menuColor: NSColor {
        switch self {
        case .yellow: return .systemYellow
        case .orange: return .systemOrange
        case .red: return .systemRed
        case .green: return .systemGreen
        case .blue: return .systemBlue
        case .purple: return .systemPurple
        case .gray: return .systemGray
        }
    }

    private static func dynamic(_ pick: @escaping (Bool) -> NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            pick(appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua)
        })
    }

    private static func rgb(_ hex: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

/// "From this many minutes on, show the truck in this colour."
struct ColorRule: Codable, Equatable, Identifiable {
    var id = UUID()
    var fromMinutes: Int
    var color: ColorChoice

    static let minutesRange = 1...999
}

extension Array where Element == ColorRule {
    /// The colour of the rule with the highest start the duration has reached, or nil for the usual colour.
    func color(for duration: TimeInterval) -> ColorChoice? {
        filter { duration >= TimeInterval($0.fromMinutes * 60) }
            .max { $0.fromMinutes < $1.fromMinutes }?.color
    }

    /// Minutes kept in range, earliest first.
    func cleaned() -> [ColorRule] {
        map { rule in
            var rule = rule
            rule.fromMinutes = Swift.min(Swift.max(rule.fromMinutes, ColorRule.minutesRange.lowerBound), ColorRule.minutesRange.upperBound)
            return rule
        }
        .sorted { $0.fromMinutes < $1.fromMinutes }
    }
}
