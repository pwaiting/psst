import AppKit
import PsstCore

extension NSApplication {
    /// The floating panel. Looked up by type because `keyWindow` is nil while
    /// the app is inactive, which is the normal state for this panel.
    var floatingPanel: FloatingPanel? {
        windows.lazy.compactMap { $0 as? FloatingPanel }.first
    }
}

/// Takes keyboard focus for an inline edit and, when appropriate, gives it back.
///
/// The panel normally never activates Psst, so clicking it doesn't disturb the
/// app the user is working in. Typing needs a real key window, so an edit that
/// starts while Psst is inactive activates Psst and remembers who had focus.
///
/// Focus goes back to that app only when the user ends the edit on purpose
/// (Return, Esc, a click on blank space) AND Psst was not already active when
/// the edit started (see `InlineEditPolicy.shouldRestoreFocus`). If Psst was
/// already active, ending an edit never switches apps.
///
/// What Psst's state was is taken from the click's mouse-down, recorded by
/// `FloatingPanel.sendEvent` before anything reacts to it. Asking later is
/// unreliable: by then Psst may have activated itself, and
/// `frontmostApplication` can lag behind.
@MainActor
enum EditFocus {
    /// The first click of the most recent click sequence, as it arrived.
    private struct FirstClick {
        let at: Date
        let psstWasActive: Bool
        /// The app that had focus, when Psst wasn't active.
        let previousApp: NSRunningApplication?
    }

    private static var firstClick: FirstClick?
    private static var previousApp: NSRunningApplication?
    private static var psstWasActiveWhenEditStarted = false
    /// When the click that started the current edit arrived.
    private static var openingClickAt: Date?
    private(set) static var isEditing = false
    /// Edits currently open. Normally 0 or 1, but starting an edit on a second
    /// item ends the first one after the second has begun, so for a moment both
    /// exist. Ending the first must not clear the second's state.
    private static var openEdits = 0

    /// Set while the user is ending an edit on purpose (a click on blank space).
    /// Taking focus away from the text view ends its edit synchronously, and
    /// that path doesn't know the user meant it, so it consults this.
    private static var deliberateReason: String?

    // MARK: - Recording clicks

    /// Called for every left mouse-down on the panel, before any view sees it.
    static func noteMouseDown(clickCount: Int) {
        guard clickCount == 1 else { return }
        let active = NSApp.isActive
        let front = NSWorkspace.shared.frontmostApplication
        let other = (front?.processIdentifier != ProcessInfo.processInfo.processIdentifier) ? front : nil
        firstClick = FirstClick(at: Date(), psstWasActive: active, previousApp: active ? nil : other)
    }

    /// Whether Psst was the active app when the current click sequence began.
    static var clickWasWhileActive: Bool {
        firstClick?.psstWasActive ?? NSApp.isActive
    }

    // MARK: - Starting an edit

    /// Starts an edit right now if Psst already holds the keyboard, with no
    /// waiting. Returns false if it doesn't, in which case use `begin()`.
    static func beginIfReady() -> Bool {
        guard let panel = NSApp.floatingPanel, NSApp.isActive, panel.isKeyWindow else { return false }
        register()
        return true
    }

    /// Activates Psst and waits until the panel is the key window and has been
    /// stable for about 100 ms (activation can briefly flap). Returns false if
    /// that doesn't happen within a second, in which case no edit starts.
    static func begin() async -> Bool {
        guard let panel = NSApp.floatingPanel else { return false }
        var stableChecks = 0
        for _ in 0..<40 {
            if NSApp.isActive && panel.isKeyWindow {
                stableChecks += 1
                if stableChecks >= 4 {
                    register()
                    return true
                }
            } else {
                stableChecks = 0
                if !NSApp.isActive { NSApp.activate() }
                panel.makeKey()
            }
            try? await Task.sleep(for: .milliseconds(25))
        }
        return false
    }

    private static func register() {
        // A hand-off between two items keeps the first edit's focus story: it
        // is still one visit to Psst.
        if openEdits == 0 {
            psstWasActiveWhenEditStarted = firstClick?.psstWasActive ?? true
            previousApp = psstWasActiveWhenEditStarted ? nil : firstClick?.previousApp
        }
        openingClickAt = firstClick?.at
        isEditing = true
        openEdits += 1
    }

    // MARK: - Ending an edit

    /// Ends the active edit as a deliberate act: saves it, and returns focus to
    /// the previous app if the policy says so.
    static func endDeliberately(reason: String, _ action: () -> Void) {
        deliberateReason = reason
        action()
        deliberateReason = nil
    }

    /// The reason and "ended on purpose" flag to use for an edit ending now.
    static func resolve(reason: String, restoreFocus: Bool) -> (reason: String, restoreFocus: Bool) {
        if let deliberateReason { return (deliberateReason, true) }
        return (reason, restoreFocus)
    }

    /// `restoreFocus` means "the user ended this deliberately"; whether focus
    /// actually moves is up to the policy.
    static func finish(reason: String, restoreFocus: Bool) {
        openEdits = max(0, openEdits - 1)
        if openEdits > 0 {
            PsstLog.edit.notice("edit ended: \(reason, privacy: .public), another edit is open")
            return
        }
        let target = previousApp
        let startedActive = psstWasActiveWhenEditStarted
        let wasActive = NSApp.isActive
        isEditing = false
        previousApp = nil
        openingClickAt = nil
        var restored = false
        if InlineEditPolicy.shouldRestoreFocus(psstWasActiveWhenEditStarted: startedActive, endedDeliberately: restoreFocus),
           wasActive, let target, !target.isTerminated {
            target.activate()
            restored = true
        }
        PsstLog.edit.notice("edit ended: \(reason, privacy: .public), startedActive=\(startedActive, privacy: .public), restoredFocus=\(restored, privacy: .public)")
    }

    // MARK: - Blank clicks

    /// Whether a click on blank panel space should end the edit, or is part of
    /// the click that opened it.
    static func blankClickOutcome(for event: NSEvent?) -> InlineEditPolicy.BlankClickOutcome {
        var insideItem = false
        if let event, let field = NSApp.floatingPanel?.firstResponder as? EditingTextView {
            let area = field.convert(field.bounds, to: nil).insetBy(dx: -6, dy: -4)
            insideItem = area.contains(event.locationInWindow)
        }
        let elapsed = openingClickAt.map { Date().timeIntervalSince($0) }
        return InlineEditPolicy.blankClickOutcome(
            clickLandedInEditedItem: insideItem,
            secondsSinceOpeningClick: elapsed,
            doubleClickInterval: NSEvent.doubleClickInterval
        )
    }
}
