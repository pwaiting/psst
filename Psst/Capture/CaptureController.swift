import AppKit
import SwiftUI
import PsstCore

/// Owns the quick-capture window: opening it, saving, dismissing, and what
/// happens to the user's focus around those.
@MainActor
final class CaptureController {
    private let capture: QuickCapture
    private let store: ItemStore
    private let panel = CapturePanel()
    /// Called after an item has been saved, so the main panel can show it.
    private let onCaptured: (Priority) -> Void

    private var isOpen = false
    /// The window has the keyboard and has settled. Until then, losing key
    /// status is activation flapping, not the user clicking away.
    private var isReady = false
    private var resignObserver: NSObjectProtocol?

    init(capture: QuickCapture, store: ItemStore, onCaptured: @escaping (Priority) -> Void) {
        self.capture = capture
        self.store = store
        self.onCaptured = onCaptured
        panel.onPriorityShortcut = { [weak self] priority in
            self?.capture.setPriority(priority)
        }
        resignObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification,
            object: panel,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isOpen, self.isReady else { return }
                // The user clicked away. Keep the text, and leave focus where
                // they put it.
                self.dismiss(reason: "clicked away", restoreFocus: false)
            }
        }
    }

    /// Opens the box, or if it is already open, gives it the keyboard again.
    func open(source: String) {
        if isOpen {
            PsstLog.capture.notice("open requested from \(source, privacy: .public) while already open; refocusing")
            focus()
            return
        }
        isOpen = true
        isReady = false
        capture.open()
        PsstLog.capture.notice("open from \(source, privacy: .public): draftChars=\(self.capture.draft.text.utf16.count) priority=\(self.capture.draft.priority.rawValue, privacy: .public)")

        // A fresh view each time, so the text field claims the keyboard anew.
        panel.contentView = FirstMouseHostingView(rootView: CaptureView(
            capture: capture,
            store: store,
            onSubmit: { [weak self] in self?.submit() },
            onSubmitAndContinue: { [weak self] in self?.submit(keepOpen: true) },
            onEscape: { [weak self] in self?.dismiss(reason: "escape", restoreFocus: true) },
            onFocusLost: { [weak self] in self?.fieldLostFocus() }
        ))
        panel.centreOnMouseScreen()

        // Must come before Psst activates: it records whether Psst was already
        // the active app, and which app to hand the keyboard back to.
        EditFocus.noteCaptureStart()
        Task { @MainActor in
            let began = Date()
            guard await EditFocus.awaitCaptureKey(panel) else {
                guard isOpen else { return }
                PsstLog.capture.notice("could not get keyboard focus; closing (draft kept)")
                dismiss(reason: "no keyboard focus", restoreFocus: true)
                return
            }
            // Closed again while we waited (Esc is impossible before ready, but
            // a dismiss from another path is not).
            guard isOpen else { return }
            isReady = true
            refocusField()
            let ms = Int(Date().timeIntervalSince(began) * 1000)
            PsstLog.capture.notice("box ready after \(ms)ms, fieldFocused=\(self.panel.firstResponder is EditingTextView, privacy: .public)")
        }
    }

    // MARK: - Focus

    /// The hotkey or menu item was used while the box is open: bring it back
    /// to the front and give the keyboard to the field.
    private func focus() {
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
        refocusField()
    }

    /// Puts the keyboard back in the text field.
    @discardableResult
    private func refocusField() -> Bool {
        guard let field = panel.contentView.flatMap(Self.findField) else { return false }
        if panel.firstResponder !== field { panel.makeFirstResponder(field) }
        return panel.firstResponder === field
    }

    private static func findField(in view: NSView) -> EditingTextView? {
        if let field = view as? EditingTextView { return field }
        for sub in view.subviews {
            if let field = findField(in: sub) { return field }
        }
        return nil
    }

    /// The text field stopped being first responder. Clicking a priority button
    /// can do that while the window is still the user's: put the keyboard back.
    /// If it can't be put back, the box would look usable but swallow nothing,
    /// so it closes (the text stays as a draft).
    private func fieldLostFocus() {
        guard isOpen else { return }
        DispatchQueue.main.async { [self] in
            guard isOpen, isReady, panel.isKeyWindow else { return }
            if !refocusField() {
                dismiss(reason: "field could not take focus", restoreFocus: false)
            }
        }
    }

    // MARK: - Save and dismiss

    private func submit(keepOpen: Bool = false) {
        guard isOpen else { return }
        let chars = capture.draft.text.utf16.count
        let priority = capture.effectivePriority
        let dated = capture.parsed != nil
        switch capture.submit() {
        case .nothingToSave:
            PsstLog.capture.notice("return on blank text: nothing saved, box stays open")
        case .saveFailed:
            PsstLog.capture.notice("save FAILED: chars=\(chars) priority=\(priority.rawValue, privacy: .public); box and draft kept")
        case .saved where keepOpen:
            // Rapid capture: the box stays, empty and ready for the next one.
            PsstLog.capture.notice("saved, adding another: chars=\(chars) priority=\(priority.rawValue, privacy: .public) dated=\(dated, privacy: .public)")
            onCaptured(priority)
            refocusField()
        case .saved:
            PsstLog.capture.notice("saved: chars=\(chars) priority=\(priority.rawValue, privacy: .public) dated=\(dated, privacy: .public)")
            close()
            onCaptured(priority)
            EditFocus.endCapture(reason: "saved", restoreFocus: true)
        }
    }

    private func dismiss(reason: String, restoreFocus: Bool) {
        guard isOpen else { return }
        capture.dismiss()
        PsstLog.capture.notice("dismissed (\(reason, privacy: .public)): draftChars=\(self.capture.draft.text.utf16.count) hasDraft=\(self.capture.hasDraft, privacy: .public)")
        close()
        EditFocus.endCapture(reason: reason, restoreFocus: restoreFocus)
    }

    private func close() {
        isOpen = false
        isReady = false
        panel.orderOut(nil)
        panel.contentView = NSView()
    }
}
