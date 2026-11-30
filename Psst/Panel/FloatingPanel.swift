import AppKit
import PsstCore

/// The always-on-top Psst window.
///
/// - Floats above other windows and follows the user across Spaces and over
///   full-screen apps.
/// - Non-activating, and key only when needed: clicking a button or blank space
///   doesn't take the keyboard from whatever the user is working in. Code that
///   needs it asks for it (inline edit, the date picker, "Show Psst").
/// - Closing it only hides it. The app keeps running.
final class FloatingPanel: NSPanel {
    static let frameAutosaveName = "PsstPanel"

    init(contentSize: NSSize) {
        super.init(
            contentRect: NSRect(origin: .zero, size: contentSize),
            styleMask: [.titled, .closable, .resizable, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        title = "Psst"
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        standardWindowButton(.miniaturizeButton)?.isHidden = true
        standardWindowButton(.zoomButton)?.isHidden = true

        isFloatingPanel = true
        // A click makes the panel key only if the clicked view says it needs it.
        // This does not affect explicit `makeKey()` calls.
        becomesKeyOnlyIfNeeded = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        hidesOnDeactivate = false
        isMovableByWindowBackground = true
        isReleasedWhenClosed = false
        minSize = NSSize(width: 300, height: 200)
    }

    override var canBecomeKey: Bool { true }

    // MARK: - Key status log

    private static var keyAttribution = PanelKeyAttribution()
    private static var inputMonitor: Any?

    /// Remembers clicks and Esc in any Psst window (the date picker's popover
    /// and the capture box too), so a key change can be explained. It only
    /// watches events on their way to Psst's own windows and passes each on
    /// unchanged. Call once at launch.
    static func startTrackingKeyTriggers() {
        guard inputMonitor == nil else { return }
        inputMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .keyDown]) { event in
            MainActor.assumeIsolated {
                if event.type == .leftMouseDown {
                    keyAttribution.note(.click, at: Date())
                } else if event.keyCode == 53 {  // Esc
                    keyAttribution.note(.escape, at: Date())
                }
            }
            return event
        }
    }

    /// Runs the work of showing the panel for a nudge, so a key change during
    /// it is logged as the nudge's.
    static func duringNudge(_ work: () -> Void) {
        keyAttribution.nudgeBegan()
        defer { keyAttribution.nudgeEnded() }
        work()
    }

    override func becomeKey() {
        super.becomeKey()
        logKeyChange("gained")
    }

    override func resignKey() {
        super.resignKey()
        logKeyChange("lost")
    }

    private func logKeyChange(_ change: String) {
        let trigger = Self.keyAttribution.trigger(at: Date()).rawValue
        PsstLog.panel.notice("panel key \(change, privacy: .public): trigger=\(trigger, privacy: .public) appActive=\(NSApp.isActive, privacy: .public)")
    }

    /// True only while the slide-in is running. A titled window is pulled back
    /// onto the screen whenever it is ordered front or resized, which would put
    /// the slide's off-screen starting frame straight back in view and make the
    /// panel appear instead of slide. Allowed only for the slide.
    var allowsOffscreenFrame = false

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        allowsOffscreenFrame ? frameRect : super.constrainFrameRect(frameRect, to: screen)
    }

    /// Diagnostic: records every left click that reaches the panel, before any
    /// view sees it. If a click is missing here, it never got to Psst; if it is
    /// here but no "edit attempt" follows, the view didn't act on it.
    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown {
            EditFocus.noteMouseDown(clickCount: event.clickCount)
            // eventNumber and timestamp identify the physical event, so a click
            // delivered twice can be told from two separate clicks.
            PsstLog.edit.notice("panel mouseDown: clicks=\(event.clickCount) appActive=\(NSApp.isActive, privacy: .public) panelKey=\(self.isKeyWindow, privacy: .public) event=\(event.eventNumber) t=\(event.timestamp, format: .fixed(precision: 4))")
        }
        super.sendEvent(event)
    }
}
