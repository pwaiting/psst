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

    /// What to do with a click on blank panel space while an edit is open.
    public enum BlankClickOutcome: Equatable, Sendable {
        /// The click is part of opening the edit. Leave the edit alone.
        case ignore
        /// The user clicked away on purpose. Save and close the edit.
        case endEdit
    }

    /// Decides whether a click on blank space really means "I'm done editing".
    ///
    /// It doesn't if it is the tail of the double-click that opened the edit:
    /// its mouse-down can land before the field exists, so the panel sees a
    /// click on nothing. Any click within `doubleClickInterval` of the click that
    /// started the edit is treated that way. A click inside the item being
    /// edited is never "blank".
    ///
    /// - Parameter secondsSinceOpeningClick: nil if unknown, which counts as
    ///   long ago.
    public static func blankClickOutcome(
        clickLandedInEditedItem: Bool,
        secondsSinceOpeningClick: TimeInterval?,
        doubleClickInterval: TimeInterval
    ) -> BlankClickOutcome {
        if clickLandedInEditedItem { return .ignore }
        if let elapsed = secondsSinceOpeningClick, elapsed >= 0, elapsed < doubleClickInterval {
            return .ignore
        }
        return .endEdit
    }

    /// Whether Psst was already the active app when the user began the gesture
    /// that opened an edit.
    ///
    /// Clicking the panel from another app first only activates Psst; the click
    /// that actually opens the edit arrives afterwards, already "active". Looking
    /// at the state when that second click arrives would wrongly say Psst was
    /// active all along. Instead, if a click reached the panel while Psst was
    /// inactive within `doubleClickInterval` before the edit began, the gesture
    /// started in another app.
    ///
    /// - Parameter secondsSinceInactiveClick: how long before the edit began a
    ///   click last reached the panel while Psst was inactive; nil if none did.
    public static func psstWasActiveWhenEditStarted(
        secondsSinceInactiveClick: TimeInterval?,
        doubleClickInterval: TimeInterval
    ) -> Bool {
        guard let elapsed = secondsSinceInactiveClick, elapsed >= 0, elapsed < doubleClickInterval else {
            return true
        }
        return false
    }

    /// Whether ending an edit should hand keyboard focus back to the app the user
    /// was in before.
    ///
    /// Only if Psst was *not* the active app when the edit started: then Psst
    /// took focus for the edit and gives it back. If Psst was already active,
    /// the user was already here, and switching apps would only throw their
    /// keyboard somewhere they didn't choose. Ending an edit by switching away
    /// yourself is never "deliberate", so it never restores.
    public static func shouldRestoreFocus(
        psstWasActiveWhenEditStarted: Bool,
        endedDeliberately: Bool
    ) -> Bool {
        endedDeliberately && !psstWasActiveWhenEditStarted
    }

    /// How a request to hand the keyboard back to another app turned out.
    public enum RestoreOutcome: Equatable, Sendable {
        /// The other app is in front and Psst's panel no longer has the keyboard.
        case verified
        /// The other app is in front, but Psst's panel still claims key status.
        case panelStillKey
        /// Psst is still the front app: the request was ignored.
        case ignored
        /// A different app is in front: the user moved on, so leave them there.
        case userMovedOn
    }

    /// Judges, some moments after asking for focus to go back, whether it did.
    ///
    /// "I asked" is not "it happened": the system can silently ignore an
    /// activation request. Only `.ignored` justifies trying again; retrying when
    /// `.userMovedOn` would drag the user away from where they chose to go.
    public static func restoreOutcome(
        frontmostPID: Int32?,
        targetPID: Int32,
        ownPID: Int32,
        panelIsKey: Bool
    ) -> RestoreOutcome {
        guard let front = frontmostPID else { return .ignored }
        if front == targetPID { return panelIsKey ? .panelStillKey : .verified }
        if front == ownPID { return .ignored }
        return .userMovedOn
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
