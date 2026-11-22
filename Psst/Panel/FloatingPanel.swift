import AppKit

/// The always-on-top Psst window.
///
/// - Floats above other windows and follows the user across Spaces and over
///   full-screen apps.
/// - Non-activating: clicking it doesn't pull focus out of whatever the user
///   is working in.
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
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        hidesOnDeactivate = false
        isMovableByWindowBackground = true
        isReleasedWhenClosed = false
        minSize = NSSize(width: 300, height: 200)
    }

    override var canBecomeKey: Bool { true }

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
