import Foundation

/// Whether a global hotkey can be expected to work, decided from three facts
/// the app can read from the hotkey library and the system.
public enum HotkeyStatus: Equatable, Sendable {
    /// Registered, and no system shortcut uses the same keys.
    case working
    /// No shortcut is set at all.
    case noShortcut
    /// The system refused the registration, for example because another app
    /// already owns the key combination.
    case registrationFailed
    /// Registration went through, but a system-wide shortcut (set in System
    /// Settings, Keyboard Shortcuts) uses the same keys and may take priority.
    case takenBySystem

    public static func evaluate(
        hasShortcut: Bool,
        registered: Bool,
        takenBySystem: Bool
    ) -> HotkeyStatus {
        guard hasShortcut else { return .noShortcut }
        guard registered else { return .registrationFailed }
        return takenBySystem ? .takenBySystem : .working
    }

    /// True when the user should be told the hotkey may not work.
    public var isProblem: Bool {
        switch self {
        case .working, .noShortcut: false
        case .registrationFailed, .takenBySystem: true
        }
    }
}
