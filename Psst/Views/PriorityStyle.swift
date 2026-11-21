import AppKit
import SwiftUI
import PsstCore

/// How each priority looks. Normal is deliberately quiet; Urgent is red.
///
/// Colours are chosen to stay readable in both light and dark mode: text uses
/// the system's adaptive colours, and card backgrounds are translucent washes
/// so the window background shows through.
extension Priority {
    /// Accent for buttons and icons.
    var tint: Color {
        switch self {
        case .normal: Color.secondary
        case .alert: Color.orange
        case .urgent: Color.red
        }
    }

    /// Colour for small text labels. Adjusted per appearance so the label
    /// keeps enough contrast on its wash (plain red on dark red is hard to read).
    var labelColor: Color {
        switch self {
        case .normal:
            Color.secondary
        case .alert:
            Color(nsColor: NSColor(name: nil) { appearance in
                appearance.isDark
                    ? NSColor(red: 1.00, green: 0.72, blue: 0.35, alpha: 1)
                    : NSColor(red: 0.70, green: 0.36, blue: 0.00, alpha: 1)
            })
        case .urgent:
            Color(nsColor: NSColor(name: nil) { appearance in
                appearance.isDark
                    ? NSColor(red: 1.00, green: 0.55, blue: 0.52, alpha: 1)
                    : NSColor(red: 0.78, green: 0.10, blue: 0.10, alpha: 1)
            })
        }
    }

    /// Background wash for an item's card.
    var wash: Color {
        switch self {
        case .normal:
            Color.primary.opacity(0.06)
        case .alert:
            Color.orange.opacity(0.16)
        case .urgent:
            Color.red.opacity(0.20)
        }
    }

    var label: String {
        switch self {
        case .normal: "Normal"
        case .alert: "Alert"
        case .urgent: "Urgent"
        }
    }
}

private extension NSAppearance {
    var isDark: Bool {
        bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }
}
