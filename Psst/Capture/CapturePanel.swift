import AppKit
import PsstCore

/// The small quick-capture window.
///
/// Like the main panel it floats over other windows, follows the user across
/// Spaces and over full-screen apps, and never closes the app. It is separate
/// from the main panel so capturing never disturbs where that panel sits.
final class CapturePanel: NSPanel {
    static let size = NSSize(width: 480, height: 232)

    /// ⌘1, ⌘2, ⌘3 was pressed.
    var onPriorityShortcut: ((Priority) -> Void)?

    init() {
        super.init(
            contentRect: NSRect(origin: .zero, size: Self.size),
            styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        title = "Quick Capture"
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        standardWindowButton(.closeButton)?.isHidden = true
        standardWindowButton(.miniaturizeButton)?.isHidden = true
        standardWindowButton(.zoomButton)?.isHidden = true

        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        hidesOnDeactivate = false
        isMovableByWindowBackground = true
        isReleasedWhenClosed = false
    }

    override var canBecomeKey: Bool { true }

    /// ⌘1 / ⌘2 / ⌘3 choose Normal / Alert / Urgent without leaving the keyboard.
    /// Handled here, not by SwiftUI, so it works whatever has the keyboard.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if modifiers == .command, let key = event.charactersIgnoringModifiers {
            let priority: Priority? = switch key {
            case "1": .normal
            case "2": .alert
            case "3": .urgent
            default: nil
            }
            if let priority {
                onPriorityShortcut?(priority)
                return true
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    /// Centres the panel, a little above the middle, on the screen the mouse
    /// is on.
    func centreOnMouseScreen() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        guard let area = screen?.visibleFrame else { return }
        let origin = NSPoint(
            x: area.midX - frame.width / 2,
            y: area.midY - frame.height / 2 + area.height * 0.08
        )
        setFrameOrigin(origin)
    }
}
