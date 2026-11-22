import AppKit
import OSLog
import SwiftUI
import PsstCore

/// Owns the floating panel: showing, hiding, sliding in, and keeping it
/// reachable. The user must never be left without a way to get to it.
@MainActor
final class PanelController {
    private let panel: FloatingPanel
    private var appearanceObservation: NSKeyValueObservation?
    private static let edgeMargin: CGFloat = 20

    init(store: ItemStore) {
        panel = FloatingPanel(contentSize: NSSize(width: 360, height: 440))

        let hosting = FirstMouseHostingView(rootView: PanelView(store: store))
        // The panel's size belongs to the user, not to SwiftUI's ideal size.
        hosting.sizingOptions = []
        panel.contentView = hosting

        // Remembers position and size across launches.
        let restored = panel.setFrameUsingName(FloatingPanel.frameAutosaveName)
        panel.setFrameAutosaveName(FloatingPanel.frameAutosaveName)
        if !restored { moveToDefaultPosition() }
        keepOnScreen()

        // Diagnostic: records which appearance the panel believes it has, so a
        // wrong-looking panel can be compared with the system setting.
        let appearanceLog = Logger(subsystem: "com.pwaiting.Psst", category: "appearance")
        appearanceObservation = panel.observe(\.effectiveAppearance, options: [.initial, .new]) { panel, _ in
            appearanceLog.notice("panel appearance: \(panel.effectiveAppearance.name.rawValue, privacy: .public)")
        }
    }

    /// Shows the panel without taking focus from the current app.
    func show() {
        keepOnScreen()
        panel.orderFrontRegardless()
    }

    /// Shows the panel and makes it the active window. Used when the user
    /// asks for it: the menu item, or launching Psst again.
    func bringToFront() {
        keepOnScreen()
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
    }

    /// Slides the panel in from the right screen edge if it is hidden. If it is
    /// already visible, it just comes to the front. Doesn't take focus.
    func slideIn() {
        guard !panel.isVisible else {
            show()
            return
        }
        keepOnScreen()
        let target = panel.frame
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              let screen = panel.screen ?? NSScreen.main else {
            panel.orderFrontRegardless()
            return
        }

        var start = target
        start.origin.x = screen.visibleFrame.maxX
        panel.setFrame(start, display: false)
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.35
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().setFrame(target, display: true)
        }
    }

    /// A nudge: slides the panel in if it is hidden, otherwise brings it to the
    /// front. Never activates Psst and never takes the keyboard, so an inline
    /// edit or the capture box in progress is undisturbed (`orderFrontRegardless`
    /// doesn't change which window is key).
    ///
    /// `highlight` lists the nudged items. Showing them (flash, pulse) is
    /// milestone 5 step 9; for now they are only logged, as a count.
    func nudge(highlight: [PsstItem.ID]) {
        PsstLog.alert.notice("panel nudge: visible=\(self.panel.isVisible, privacy: .public) key=\(self.panel.isKeyWindow, privacy: .public) items=\(highlight.count)")
        slideIn()
    }

    // MARK: - Positioning

    private func moveToDefaultPosition() {
        guard let screen = NSScreen.main else { return }
        let area = screen.visibleFrame
        let size = panel.frame.size
        panel.setFrameOrigin(NSPoint(
            x: area.maxX - size.width - Self.edgeMargin,
            y: area.maxY - size.height - Self.edgeMargin
        ))
    }

    /// If the saved position is no longer on any screen (a monitor was
    /// unplugged, or the panel was dragged away), put it back in view.
    private func keepOnScreen() {
        let minimumVisible: CGFloat = 80
        let onScreen = NSScreen.screens.contains { screen in
            let overlap = screen.visibleFrame.intersection(panel.frame)
            return overlap.width >= minimumVisible && overlap.height >= minimumVisible
        }
        if !onScreen { moveToDefaultPosition() }
    }
}

/// Lets the very first click on the panel reach its views, even when Psst is
/// not the active app. Without this a click can be spent just focusing the
/// window, and the first click of a quick double-click is lost.
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
