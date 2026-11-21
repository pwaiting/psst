import SwiftUI
import PsstCore

/// How each priority looks. Normal is deliberately quiet; Urgent is red.
extension Priority {
    var tint: Color {
        switch self {
        case .normal: Color.secondary
        case .alert: Color.orange
        case .urgent: Color.red
        }
    }

    /// Background wash for an item's card.
    var wash: Color {
        switch self {
        case .normal: Color.primary.opacity(0.05)
        case .alert: Color.orange.opacity(0.14)
        case .urgent: Color.red.opacity(0.18)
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
