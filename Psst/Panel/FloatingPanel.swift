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
}
