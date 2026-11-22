import Foundation

/// Rules for editing an item's text in place. Pure logic, so it can be tested
/// without any UI and reused by an iPhone app.
public enum InlineEditPolicy {
    /// Where the insertion point goes when an edit opens: after the last
    /// character, so the first keystroke extends the thought instead of
    /// replacing it. Counted in UTF-16 units, which is what `NSRange` uses.
    public static func caretOffset(in text: String) -> Int {
        text.utf16.count
    }

    /// Whether a mouse click on a freshly opened edit field should be ignored.
    ///
    /// A quick double-click on an item opens the field on the first click, so
    /// the second click lands on the new field and would select a word instead
    /// of leaving the insertion point at the end. That second click (and any
    /// third) belongs to the gesture that opened the field, not to the editor.
    /// A single click is always the user placing the insertion point.
    public static func shouldSwallowClick(
        clickCount: Int,
        secondsSinceFieldShown: TimeInterval,
        doubleClickInterval: TimeInterval
    ) -> Bool {
        clickCount >= 2
            && secondsSinceFieldShown >= 0
            && secondsSinceFieldShown < doubleClickInterval
    }

    /// A short one-line excerpt of an item's text for diagnostic logs. Line
    /// breaks show as "⏎" so wrapped and multi-line text can be told apart.
    public static func logPreview(_ text: String, limit: Int = 60) -> String {
        let flattened = text
            .replacingOccurrences(of: "\r\n", with: "⏎")
            .replacingOccurrences(of: "\n", with: "⏎")
            .replacingOccurrences(of: "\r", with: "⏎")
        guard flattened.count > limit else { return flattened }
        return String(flattened.prefix(limit)) + "…"
    }
}
