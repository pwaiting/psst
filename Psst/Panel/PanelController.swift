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

    init(store: ItemStore, settings: SettingsStore, sound: NudgeSound) {
        panel = FloatingPanel(contentSize: NSSize(width: 360, height: 440))

        let hosting = FirstMouseHostingView(rootView: PanelView(
            store: store,
            settings: settings,
            celebrate: { [weak sound] in sound?.celebrate() }
        ))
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

    /// How long the slide-in (or the Reduce Motion fade) takes.
    private static let slideDuration: TimeInterval = 0.25
    /// True from the start of a slide to its end, so a second nudge arriving
    /// mid-slide just fronts the panel and nothing repositions it.
    private var isSliding = false

    /// Brings the panel on screen without taking focus.
    /// - Hidden: slides in from the nearest screen edge (about 250 ms). With
    ///   Reduce Motion on, or when another display sits where it would slide
    ///   across, it fades in at its place instead.
    /// - Already visible: just comes to the front (there is nothing to slide).
    func slideIn() {
        guard !isSliding else {
            panel.orderFrontRegardless()
            return
        }
        guard !panel.isVisible else {
            show()
            return
        }
        keepOnScreen()
        let target = panel.frame
        let screen = NSScreen.screens.first { $0.frame.intersects(target) } ?? NSScreen.main
        guard let screen else {
            panel.orderFrontRegardless()
            return
        }

        let fromRight = target.midX >= screen.frame.midX
        let neighbourInTheWay = NSScreen.screens.contains { other in
            guard other != screen else { return false }
            return fromRight
                ? other.frame.minX >= screen.frame.maxX - 1
                : other.frame.maxX <= screen.frame.minX + 1
        }
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        isSliding = true
        let how = reduceMotion || neighbourInTheWay ? "fade" : (fromRight ? "slide from right" : "slide from left")
        PsstLog.alert.notice("panel entering: \(how, privacy: .public)")

        if reduceMotion || neighbourInTheWay {
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { context in
                context.duration = Self.slideDuration
                panel.animator().alphaValue = 1
            } completionHandler: { [weak self] in
                MainActor.assumeIsolated {
                    self?.panel.alphaValue = 1
                    self?.isSliding = false
                }
            }
            return
        }

        var start = target
        start.origin.x = fromRight ? screen.frame.maxX : screen.frame.minX - target.width
        panel.allowsOffscreenFrame = true
        panel.alphaValue = 1
        panel.setFrame(start, display: false)
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Self.slideDuration
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().setFrame(target, display: true)
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.panel.allowsOffscreenFrame = false
                // Whatever happened mid-slide, end exactly where it belongs.
                if self.panel.frame != target { self.panel.setFrame(target, display: true) }
                self.isSliding = false
            }
        }
    }

    /// A nudge: slides the panel in if it is hidden, otherwise brings it to the
    /// front. Never activates Psst and never takes the keyboard, so an inline
    /// edit or the capture box in progress is undisturbed (`orderFrontRegardless`
    /// doesn't change which window is key).
    ///
    /// `nudged` lists the items that nudged (only the count is logged). Which
    /// card is waiting is drawn by the cards themselves: an unanswered nudge
    /// pulses until it is answered (`NudgeCues.pulse`), so nothing is flashed here.
    func nudge(nudged: [PsstItem.ID]) {
        PsstLog.alert.notice("panel nudge: visible=\(self.panel.isVisible, privacy: .public) key=\(self.panel.isKeyWindow, privacy: .public) items=\(nudged.count)")
        FloatingPanel.duringNudge { slideIn() }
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
        // Mid-slide the frame is deliberately partly off screen.
        guard !isSliding else { return }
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
