import AppKit
import KeyboardShortcuts
import PsstCore

extension KeyboardShortcuts.Name {
    /// Default ⌃⌥Space: clear of Spotlight (⌘Space) and Alfred (⌥Space), and
    /// hard to hit by accident. Milestone 7's Settings adds the recorder.
    static let quickCapture = Self(
        "quickCapture",
        initial: .init(.space, modifiers: [.control, .option])
    )
}

/// The global hotkey for quick capture, and whether it can be expected to work.
///
/// KeyboardShortcuts registers a Carbon hotkey (no Accessibility permission).
/// The library doesn't call back on a failed registration, but it does record
/// the outcome: `isEnabled(for:)` is false when handlers exist and a shortcut is
/// set, yet no hotkey could be registered. Separately, `isTakenBySystem` reads
/// the system-wide shortcuts from System Settings. Between them these catch the
/// two ways the key can be unavailable. What they cannot see is another app
/// that grabs keys some other way (an event tap): that fails silently, so the
/// menu always offers Quick Capture too.
@MainActor
@Observable
final class CaptureHotkey {
    private(set) var status: HotkeyStatus = .working
    /// For the menu, e.g. "⌃⌥Space". Nil if no shortcut is set.
    private(set) var shortcutText: String?

    @ObservationIgnored private var menuObserver: NSObjectProtocol?

    /// Registers the hotkey and records whether that worked.
    func install(onPress: @escaping @MainActor () -> Void) {
        KeyboardShortcuts.onKeyDown(for: .quickCapture) {
            // Carbon delivers hotkeys on the main thread.
            MainActor.assumeIsolated { onPress() }
        }
        refresh()
        // Another app may have taken the key (or the user a system shortcut)
        // since launch, so look again whenever a menu opens.
        menuObserver = NotificationCenter.default.addObserver(
            forName: NSMenu.didBeginTrackingNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    func refresh() {
        let shortcut = KeyboardShortcuts.getShortcut(for: .quickCapture)
        let new = HotkeyStatus.evaluate(
            hasShortcut: shortcut != nil,
            registered: KeyboardShortcuts.isEnabled(for: .quickCapture),
            takenBySystem: shortcut?.isTakenBySystem ?? false
        )
        shortcutText = shortcut?.description
        guard new != status || !hasLogged else { return }
        status = new
        hasLogged = true
        PsstLog.capture.notice("hotkey \(shortcut?.description ?? "none", privacy: .public): \(String(describing: new), privacy: .public)")
    }

    @ObservationIgnored private var hasLogged = false

    /// The line shown in the bell menu when the hotkey may not work.
    var problemMessage: String? {
        guard status.isProblem else { return nil }
        let keys = shortcutText ?? "The hotkey"
        switch status {
        case .registrationFailed:
            return "\(keys) is already in use by another app. Use Quick Capture from this menu."
        case .takenBySystem:
            return "\(keys) is also a macOS shortcut and may not reach Psst. Use Quick Capture from this menu."
        case .working, .noShortcut:
            return nil
        }
    }
}
