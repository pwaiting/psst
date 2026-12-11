import AppKit
import SwiftUI
import PsstCore

/// A multi-line text editor for changing an item's text in place.
///
/// This is an `NSTextView` rather than a SwiftUI `TextField` on purpose. The
/// SwiftUI field gave no control over three things that matter here: whether it
/// really had keyboard focus (its focus state could flip on its own), where the
/// insertion point started (it selected everything), and how tall it was (a
/// wrapped item could show only its first line). Here the text view takes focus
/// itself, puts the insertion point at the end, and is sized from its own
/// layout, so every wrapped line is visible.
struct InlineTextEditor: NSViewRepresentable {
    @Binding var text: String
    let font: NSFont
    /// Return was pressed.
    let onReturn: () -> Void
    /// Escape was pressed.
    let onEscape: () -> Void
    /// The text view stopped being the first responder for any other reason.
    let onFocusLost: () -> Void
    /// Shift-Return was pressed (quick capture: save and add another). When
    /// nil, Shift-Return behaves like Return.
    var onShiftReturn: (() -> Void)? = nil

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> EditingTextView {
        // TextKit 1 explicitly: measuring height needs the layout manager, and
        // touching it on a TextKit 2 view silently switches modes mid-flight.
        let view = EditingTextView(usingTextLayoutManager: false)
        view.delegate = context.coordinator
        view.isRichText = false
        view.allowsUndo = true
        view.drawsBackground = false
        view.focusRingType = .none
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.isHorizontallyResizable = false
        view.isVerticallyResizable = false
        view.textColor = .labelColor
        view.font = font
        view.string = text
        view.onFocusLost = { [coordinator = context.coordinator] in coordinator.parent.onFocusLost() }
        return view
    }

    func updateNSView(_ view: EditingTextView, context: Context) {
        context.coordinator.parent = self
        if view.font != font { view.font = font }
        if view.string != text { view.string = text }
    }

    /// Reports the height the text needs at the proposed width, so SwiftUI gives
    /// the field room for every wrapped line.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView view: EditingTextView, context: Context) -> CGSize? {
        let width: CGFloat
        if let proposed = proposal.width, proposed.isFinite, proposed > 0 {
            width = proposed
        } else {
            width = max(view.bounds.width, 200)
        }
        return CGSize(width: width, height: view.height(fittingWidth: width))
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: InlineTextEditor

        init(_ parent: InlineTextEditor) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            if parent.text != view.string { parent.text = view.string }
        }

        func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.insertNewline(_:)):
                // Option-Return still inserts a line break; plain Return saves.
                if let onShiftReturn = parent.onShiftReturn,
                   NSApp.currentEvent?.modifierFlags.contains(.shift) == true {
                    onShiftReturn()
                } else {
                    parent.onReturn()
                }
                return true
            case #selector(NSResponder.cancelOperation(_:)):
                parent.onEscape()
                return true
            default:
                return false
            }
        }
    }
}

/// The `NSTextView` behind `InlineTextEditor`. Takes keyboard focus as soon as it
/// is in a window, and logs what it looks like (sizes and counts, never the text)
/// so a misbehaving edit can be diagnosed from the log alone.
final class EditingTextView: NSTextView {
    var onFocusLost: (() -> Void)?
    /// When this view took focus. Used to recognise the tail of the double-click
    /// that opened it.
    private var focusedAt: Date?
    private var hasEnded = false

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else { return }
        // Let SwiftUI finish its first layout pass before taking focus.
        DispatchQueue.main.async { [weak self] in self?.claimFocus(attempt: 0) }
    }

    private func claimFocus(attempt: Int) {
        guard let window, !hasEnded else { return }
        if window.firstResponder !== self { window.makeFirstResponder(self) }

        if window.firstResponder === self {
            focusedAt = Date()
            placeCaretAtEnd()
            logSnapshot("edit field ready")
            // The field is laid out again once SwiftUI has applied its size.
            // Record the settled state too, and keep the caret at the end.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                guard let self, self.window?.firstResponder === self else { return }
                self.placeCaretAtEnd()
                self.logSnapshot("edit field settled")
            }
        } else if attempt < 5 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                self?.claimFocus(attempt: attempt + 1)
            }
        } else {
            // A field that can't take the keyboard would swallow nothing and
            // look editable. Close it instead; the text is saved unchanged.
            PsstLog.edit.notice("edit field could not take focus; closing it")
            onFocusLost?()
        }
    }

    private func placeCaretAtEnd() {
        let end = NSRange(location: InlineEditPolicy.caretOffset(in: string), length: 0)
        setSelectedRange(end)
        scrollRangeToVisible(end)
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned {
            hasEnded = true
            onFocusLost?()
        }
        return resigned
    }

    override func mouseDown(with event: NSEvent) {
        if let focusedAt,
           InlineEditPolicy.shouldSwallowClick(
               clickCount: event.clickCount,
               secondsSinceFieldShown: Date().timeIntervalSince(focusedAt),
               doubleClickInterval: NSEvent.doubleClickInterval
           ) {
            PsstLog.edit.notice("edit field ignored click \(event.clickCount) of the opening double-click")
            return
        }
        super.mouseDown(with: event)
    }

    // MARK: - Sizing

    /// The height needed to show all the text when laid out `width` wide.
    func height(fittingWidth width: CGFloat) -> CGFloat {
        guard let container = textContainer, let layout = layoutManager else { return 0 }
        container.containerSize = NSSize(width: width, height: .greatestFiniteMagnitude)
        layout.ensureLayout(for: container)
        let used = layout.usedRect(for: container).height
        let oneLine = layout.defaultLineHeight(for: font ?? .systemFont(ofSize: NSFont.systemFontSize))
        return ceil(max(used, oneLine))
    }

    // MARK: - Diagnostics

    private func logSnapshot(_ event: String) {
        let selection = selectedRange()
        let used = layoutManager.flatMap { layout in
            textContainer.map { layout.usedRect(for: $0).height }
        } ?? 0
        let lines = lineCount()
        PsstLog.edit.notice("""
            \(event, privacy: .public): chars=\(self.string.utf16.count) lines=\(lines) \
            selection=\(selection.location),\(selection.length) \
            frame=\(Int(self.frame.width))x\(Int(self.frame.height)) \
            containerWidth=\(Int(self.textContainer?.containerSize.width ?? 0)) usedHeight=\(Int(used)) \
            visible=\(Int(self.visibleRect.width))x\(Int(self.visibleRect.height)) \
            firstResponder=\(self.window?.firstResponder === self, privacy: .public)
            """)
    }

    private func lineCount() -> Int {
        guard let layout = layoutManager else { return 0 }
        var count = 0
        var index = 0
        let glyphs = layout.numberOfGlyphs
        while index < glyphs {
            var range = NSRange()
            layout.lineFragmentRect(forGlyphAt: index, effectiveRange: &range)
            count += 1
            index = NSMaxRange(range)
        }
        return count
    }
}
