import AppKit
import OSLog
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
/// Whether Psst "was already active" is decided from the gesture's first click,
/// not from the click that happens to open the edit. Clicking the panel from
/// another app first only activates Psst; the click that opens the edit arrives
/// afterwards and sees Psst active. So every click that reaches the panel while
/// Psst is inactive is recorded (by `FloatingPanel.sendEvent`, before anything
/// reacts), and an edit that begins within the double-click interval of one
/// counts as having started in the other app. The app to return to comes from a
/// history of activations, not from `frontmostApplication`, which lags.
@MainActor
enum EditFocus {
    /// A click that reached the panel while Psst was inactive.
    private struct InactiveClick {
        let at: Date
        /// The app that had focus before Psst.
        let previousApp: NSRunningApplication?
    }

    private static var lastInactiveClick: InactiveClick?
    private static var lastFirstClickAt: Date?
    private static var activations = ActivationHistory()
    private static var activationObserver: NSObjectProtocol?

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

    // MARK: - Recording activations and clicks

    private static var ownPID: Int32 { ProcessInfo.processInfo.processIdentifier }

    /// Starts remembering which apps come to the front. Call once at launch.
    static func startTracking() {
        guard activationObserver == nil else { return }
        if let front = NSWorkspace.shared.frontmostApplication {
            activations.record(front.processIdentifier)
        }
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            MainActor.assumeIsolated { activations.record(app.processIdentifier) }
        }
    }

    /// The app the user was in before Psst: the most recently activated app that
    /// is still running and isn't Psst.
    private static func appBeforePsst() -> NSRunningApplication? {
        for pid in activations.recent(excluding: ownPID) {
            if let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated { return app }
        }
        return nil
    }

    /// Called for every left mouse-down on the panel, before any view sees it.
    static func noteMouseDown(clickCount: Int) {
        let now = Date()
        if clickCount == 1 { lastFirstClickAt = now }
        if !NSApp.isActive {
            lastInactiveClick = InactiveClick(at: now, previousApp: appBeforePsst())
        }
    }

    /// The most recent inactive click, if it is recent enough to be part of the
    /// gesture that is opening an edit now.
    private static var gestureStartClick: InactiveClick? {
        guard let click = lastInactiveClick else { return nil }
        let startedActive = InlineEditPolicy.psstWasActiveWhenEditStarted(
            secondsSinceInactiveClick: Date().timeIntervalSince(click.at),
            doubleClickInterval: NSEvent.doubleClickInterval
        )
        return startedActive ? nil : click
    }

    /// Whether Psst was already the active app when the gesture that is opening
    /// an edit now began.
    static var gestureStartedWhileActive: Bool { gestureStartClick == nil }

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
        let start = gestureStartClick
        // A hand-off between two items keeps the first edit's focus story: it
        // is still one visit to Psst.
        if openEdits == 0 {
            psstWasActiveWhenEditStarted = (start == nil)
            previousApp = start?.previousApp
        }
        openingClickAt = start?.at ?? lastFirstClickAt
        lastInactiveClick = nil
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
        var restoreRequested = false
        if InlineEditPolicy.shouldRestoreFocus(psstWasActiveWhenEditStarted: startedActive, endedDeliberately: restoreFocus),
           wasActive, let target, !target.isTerminated {
            requestRestore(to: target)
            restoreRequested = true
        }
        // "requested" is all this line can know. The outcome is logged later by
        // `verifyRestore`, because the system can ignore the request.
        PsstLog.edit.notice("edit ended: \(reason, privacy: .public), startedActive=\(startedActive, privacy: .public), restoreRequested=\(restoreRequested, privacy: .public), previousApp=\(target?.bundleIdentifier ?? "none", privacy: .public)")
    }

    // MARK: - Handing the keyboard back

    /// Asks the system to put `target` back in front.
    ///
    /// Since macOS 14 activation is cooperative: an app can't simply pull another
    /// app forward, the active app has to hand activation over. Psst is the
    /// active app here, so it yields to the target and then activates it on its
    /// own behalf. A plain `activate()` is silently ignored.
    private static func requestRestore(to target: NSRunningApplication, log: Logger = PsstLog.edit) {
        NSApp.yieldActivation(to: target)
        let accepted = target.activate(from: NSRunningApplication.current, options: [])
        log.notice("restore requested: target=\(target.bundleIdentifier ?? "?", privacy: .public) accepted=\(accepted, privacy: .public)")
        verifyRestore(target, attempt: 1, log: log)
    }

    /// Checks, shortly afterwards, that focus really moved, and says so in the
    /// log either way. If the request was ignored, tries once more by a
    /// different route. If the user has gone somewhere else meanwhile, leaves
    /// them there.
    private static func verifyRestore(_ target: NSRunningApplication, attempt: Int, log: Logger = PsstLog.edit) {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(250))
            let front = NSWorkspace.shared.frontmostApplication
            let panel = NSApp.floatingPanel
            let outcome = InlineEditPolicy.restoreOutcome(
                frontmostPID: front?.processIdentifier,
                targetPID: target.processIdentifier,
                ownPID: ownPID,
                panelIsKey: panel?.isKeyWindow ?? false
            )
            let frontID = front?.bundleIdentifier ?? "none"
            let panelKey = panel?.isKeyWindow ?? false
            switch outcome {
            case .verified:
                log.notice("restore verified: frontmost=\(frontID, privacy: .public) panelKey=\(panelKey, privacy: .public) attempt=\(attempt)")
            case .panelStillKey:
                // LOAD-BEARING, do not remove. Hand-testing showed that after the
                // previous app is activated, the panel does NOT lose key status
                // by itself: this branch ran on every successful restore. Left
                // key, the panel keeps claiming the keyboard even though another
                // app is in front. Resigning it here is what makes typing go to
                // the restored app.
                panel?.resignKey()
                log.notice("restore: target is frontmost but panel was still key; resigned it (attempt=\(attempt))")
            case .userMovedOn:
                log.notice("restore skipped: user moved on to \(frontID, privacy: .public) (attempt=\(attempt))")
            case .ignored:
                if attempt == 1 {
                    log.notice("restore FAILED: frontmost=\(frontID, privacy: .public) panelKey=\(panelKey, privacy: .public); trying fallback")
                    openViaWorkspace(target, log: log)
                    verifyRestore(target, attempt: 2, log: log)
                } else {
                    log.notice("restore FAILED after fallback: frontmost=\(frontID, privacy: .public) panelKey=\(panelKey, privacy: .public)")
                }
            }
        }
    }

    /// Fallback: ask Launch Services to bring the app forward, which doesn't
    /// depend on Psst's own activation state.
    private static func openViaWorkspace(_ target: NSRunningApplication, log: Logger) {
        guard let url = target.bundleURL else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, error in
            if let error {
                log.notice("restore fallback error: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    // MARK: - Quick capture

    // The capture box borrows the keyboard the same way an inline edit does:
    // Psst becomes active so typing reaches it, the app the user was in is
    // remembered, and it is handed back afterwards only if Psst was NOT active
    // when the capture began (see `InlineEditPolicy.shouldRestoreFocus`). The
    // hand-back reuses `requestRestore`/`verifyRestore`, including the
    // load-bearing `resignKey`, but logs under the `capture` category.

    private static var captureVisitOpen = false
    private static var captureStartedActive = false
    private static var captureTarget: NSRunningApplication?

    /// Call when the capture box opens, before Psst activates: that is the only
    /// moment "was Psst active?" and "who was in front?" can still be answered.
    static func noteCaptureStart() {
        guard !captureVisitOpen else { return }
        captureVisitOpen = true
        captureStartedActive = NSApp.isActive
        captureTarget = captureStartedActive ? nil : appBeforePsst()
        PsstLog.capture.notice("capture focus: startedActive=\(captureStartedActive, privacy: .public) previousApp=\(captureTarget?.bundleIdentifier ?? "none", privacy: .public)")
    }

    /// Activates Psst and shows `panel` until it is key and has been stable for
    /// about 100 ms. Returns false if that doesn't happen within a second.
    static func awaitCaptureKey(_ panel: NSPanel) async -> Bool {
        var stableChecks = 0
        for _ in 0..<40 {
            if NSApp.isActive && panel.isKeyWindow {
                stableChecks += 1
                if stableChecks >= 4 { return true }
            } else {
                stableChecks = 0
                if !NSApp.isActive { NSApp.activate() }
                panel.makeKeyAndOrderFront(nil)
            }
            try? await Task.sleep(for: .milliseconds(25))
        }
        return false
    }

    /// The capture box has closed. `restoreFocus` means the user ended it on
    /// purpose (saved, or pressed Esc); a click away never restores.
    static func endCapture(reason: String, restoreFocus: Bool) {
        guard captureVisitOpen else { return }
        captureVisitOpen = false
        let target = captureTarget
        let startedActive = captureStartedActive
        captureTarget = nil

        var restoreRequested = false
        if InlineEditPolicy.shouldRestoreFocus(psstWasActiveWhenEditStarted: startedActive, endedDeliberately: restoreFocus),
           NSApp.isActive, let target, !target.isTerminated {
            requestRestore(to: target, log: PsstLog.capture)
            restoreRequested = true
        }
        // "requested" only means the call was made; `verifyRestore` logs the outcome.
        PsstLog.capture.notice("capture ended: \(reason, privacy: .public), startedActive=\(startedActive, privacy: .public), restoreRequested=\(restoreRequested, privacy: .public)")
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
