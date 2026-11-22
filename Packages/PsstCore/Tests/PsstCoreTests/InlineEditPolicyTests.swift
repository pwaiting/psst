import Foundation
import Testing
@testable import PsstCore

@Suite struct InlineEditPolicyTests {
    // MARK: - Caret

    @Test func caretGoesAfterTheLastCharacter() {
        #expect(InlineEditPolicy.caretOffset(in: "") == 0)
        #expect(InlineEditPolicy.caretOffset(in: "buy milk") == 8)
    }

    @Test func caretCountsUTF16UnitsSoItMatchesNSRange() {
        // One emoji is one Character but two UTF-16 units; a caret placed by
        // Character count would land in the middle of the text.
        let text = "call mum 📞"
        #expect(text.count == 10)
        #expect(InlineEditPolicy.caretOffset(in: text) == 11)
        #expect(NSRange(location: InlineEditPolicy.caretOffset(in: text), length: 0).location == (text as NSString).length)
    }

    @Test func caretAtEndOfMultiLineTextCountsEveryLine() {
        let text = "first line\nsecond line that wraps"
        #expect(InlineEditPolicy.caretOffset(in: text) == (text as NSString).length)
    }

    // MARK: - Swallowing the second click of the opening double-click

    @Test func secondClickRightAfterTheFieldOpensIsSwallowed() {
        #expect(InlineEditPolicy.shouldSwallowClick(clickCount: 2, secondsSinceFieldShown: 0.05, doubleClickInterval: 0.5))
        #expect(InlineEditPolicy.shouldSwallowClick(clickCount: 3, secondsSinceFieldShown: 0.2, doubleClickInterval: 0.5))
    }

    @Test func aSingleClickIsNeverSwallowed() {
        #expect(!InlineEditPolicy.shouldSwallowClick(clickCount: 1, secondsSinceFieldShown: 0, doubleClickInterval: 0.5))
        #expect(!InlineEditPolicy.shouldSwallowClick(clickCount: 1, secondsSinceFieldShown: 0.1, doubleClickInterval: 0.5))
    }

    @Test func aLaterDoubleClickSelectsAWordAsUsual() {
        #expect(!InlineEditPolicy.shouldSwallowClick(clickCount: 2, secondsSinceFieldShown: 0.5, doubleClickInterval: 0.5))
        #expect(!InlineEditPolicy.shouldSwallowClick(clickCount: 2, secondsSinceFieldShown: 3, doubleClickInterval: 0.5))
    }

    @Test func aClockGoingBackwardsDoesNotSwallowClicks() {
        #expect(!InlineEditPolicy.shouldSwallowClick(clickCount: 2, secondsSinceFieldShown: -1, doubleClickInterval: 0.5))
    }

    // MARK: - Log preview

    @Test func previewShowsLineBreaksAndKeepsShortTextWhole() {
        #expect(InlineEditPolicy.logPreview("a\nb") == "a⏎b")
        #expect(InlineEditPolicy.logPreview("a\r\nb") == "a⏎b")
        #expect(InlineEditPolicy.logPreview("short") == "short")
    }

    @Test func previewTruncatesLongText() {
        let long = String(repeating: "x", count: 100)
        let preview = InlineEditPolicy.logPreview(long, limit: 10)
        #expect(preview == String(repeating: "x", count: 10) + "…")
    }

    @Test func previewNeverSplitsAnEmoji() {
        let preview = InlineEditPolicy.logPreview("📞📞📞", limit: 2)
        #expect(preview == "📞📞…")
    }

    // MARK: - Blank clicks and focus restore, as whole scenarios

    private let interval: TimeInterval = 0.5

    /// What a click on empty space does `seconds` after the click that opened the edit.
    private func blankClick(after seconds: TimeInterval?, insideItem: Bool = false) -> InlineEditPolicy.BlankClickOutcome {
        InlineEditPolicy.blankClickOutcome(
            clickLandedInEditedItem: insideItem,
            secondsSinceOpeningClick: seconds,
            doubleClickInterval: interval
        )
    }

    @Test func doubleClickWhilePsstIsActive() {
        // Click 2 lands ~80ms after click 1, before the field exists, so the
        // panel sees it as a click on blank space. It must not end the edit...
        #expect(blankClick(after: 0.08) == .ignore)
        // ...and when the user later finishes, focus stays put: Psst was
        // already the active app.
        #expect(!InlineEditPolicy.shouldRestoreFocus(psstWasActiveWhenEditStarted: true, endedDeliberately: true))
    }

    @Test func doubleClickFromAnotherApp() {
        // Both mouse-downs can arrive together; the second is still swallowed.
        #expect(blankClick(after: 0.0) == .ignore)
        #expect(blankClick(after: 0.15) == .ignore)
        // Finishing deliberately gives the keyboard back to the app the user left.
        #expect(InlineEditPolicy.shouldRestoreFocus(psstWasActiveWhenEditStarted: false, endedDeliberately: true))
    }

    @Test func blankClickAfterTheDoubleClickIntervalEndsTheEdit() {
        #expect(blankClick(after: 0.5) == .endEdit)
        #expect(blankClick(after: 2) == .endEdit)
        // An unknown opening time never traps the user in an edit.
        #expect(blankClick(after: nil) == .endEdit)
        // A clock that went backwards doesn't either.
        #expect(blankClick(after: -1) == .endEdit)
    }

    @Test func aClickInsideTheEditedItemIsNeverBlank() {
        #expect(blankClick(after: 5, insideItem: true) == .ignore)
        #expect(blankClick(after: nil, insideItem: true) == .ignore)
    }

    @Test func focusIsRestoredOnlyWhenPsstWasNotActiveAndTheUserEndedTheEdit() {
        for (wasActive, deliberate, expected) in [
            (false, true, true),    // came from another app, user is done: give focus back
            (false, false, false),  // came from another app, but the user switched away themselves
            (true, true, false),    // Psst was already active: never switch apps
            (true, false, false),
        ] {
            #expect(
                InlineEditPolicy.shouldRestoreFocus(psstWasActiveWhenEditStarted: wasActive, endedDeliberately: deliberate) == expected,
                "wasActive=\(wasActive) deliberate=\(deliberate)"
            )
        }
    }

    // MARK: - Where the gesture began

    /// The whole decision for one edit: did Psst start active, and does ending the
    /// edit deliberately give focus back?
    private func restoresFocus(inactiveClickAgo: TimeInterval?) -> Bool {
        let startedActive = InlineEditPolicy.psstWasActiveWhenEditStarted(
            secondsSinceInactiveClick: inactiveClickAgo,
            doubleClickInterval: interval
        )
        return InlineEditPolicy.shouldRestoreFocus(psstWasActiveWhenEditStarted: startedActive, endedDeliberately: true)
    }

    @Test func activatingClickFromAnotherAppThenEditRestoresFocusOnReturnAndBlankClick() {
        // From the log: the activating click reached the panel while Psst was
        // inactive, and the edit began ~136ms later, when Psst was already active.
        #expect(!InlineEditPolicy.psstWasActiveWhenEditStarted(secondsSinceInactiveClick: 0.136, doubleClickInterval: interval))
        // Return and a blank click both count as the user ending the edit.
        #expect(restoresFocus(inactiveClickAgo: 0.136))
        #expect(restoresFocus(inactiveClickAgo: 0))
        // The edit's own opening-click rule still protects the blank click that follows.
        #expect(blankClick(after: 0.136) == .ignore)
        #expect(blankClick(after: 1.5) == .endEdit)
    }

    @Test func alreadyActiveNeverRestores() {
        #expect(InlineEditPolicy.psstWasActiveWhenEditStarted(secondsSinceInactiveClick: nil, doubleClickInterval: interval))
        #expect(!restoresFocus(inactiveClickAgo: nil))
    }

    @Test func anOldInactiveClickDoesNotMakeALaterEditCountAsFromAnotherApp() {
        #expect(!restoresFocus(inactiveClickAgo: 0.5))
        #expect(!restoresFocus(inactiveClickAgo: 30))
        // A clock that went backwards is treated as "no recent inactive click".
        #expect(!restoresFocus(inactiveClickAgo: -1))
    }

    @Test func endingByTheUserSwitchingAwayNeverRestoresEvenFromAnotherApp() {
        #expect(!InlineEditPolicy.shouldRestoreFocus(psstWasActiveWhenEditStarted: false, endedDeliberately: false))
    }

    // MARK: - Verifying a restore

    private func outcome(front: Int32?, panelKey: Bool = false) -> InlineEditPolicy.RestoreOutcome {
        InlineEditPolicy.restoreOutcome(frontmostPID: front, targetPID: 100, ownPID: 999, panelIsKey: panelKey)
    }

    @Test func restoreIsVerifiedOnlyWhenTheTargetIsFrontAndThePanelLetGo() {
        #expect(outcome(front: 100) == .verified)
        #expect(outcome(front: 100, panelKey: true) == .panelStillKey)
    }

    @Test func aRestoreThatLeavesPsstInFrontIsReportedAsIgnored() {
        // The failure seen in testing: the call was made, nothing happened.
        #expect(outcome(front: 999) == .ignored)
        #expect(outcome(front: 999, panelKey: true) == .ignored)
        #expect(outcome(front: nil) == .ignored)
    }

    @Test func aDifferentAppInFrontMeansTheUserMovedOn() {
        // Retrying here would yank the user back from where they went.
        #expect(outcome(front: 555) == .userMovedOn)
    }
}

@Suite struct ActivationHistoryTests {
    @Test func returnsTheMostRecentOtherAppFirst() {
        var history = ActivationHistory()
        history.record(100)  // TextEdit
        history.record(200)  // Safari
        history.record(999)  // Psst
        #expect(history.recent(excluding: 999) == [200, 100])
    }

    @Test func psstActivatingDoesNotHideTheAppBeforeIt() {
        var history = ActivationHistory()
        history.record(100)
        history.record(999)
        history.record(999)
        #expect(history.recent(excluding: 999).first == 100)
    }

    @Test func reactivatingAnAppMovesItToTheFront() {
        var history = ActivationHistory()
        history.record(100)
        history.record(200)
        history.record(100)
        #expect(history.recent(excluding: 999) == [100, 200])
    }

    @Test func emptyHistoryHasNoPreviousApp() {
        #expect(ActivationHistory().recent(excluding: 999).isEmpty)
    }

    @Test func oldestEntriesAreDroppedAtCapacity() {
        var history = ActivationHistory(capacity: 3)
        for pid in [1, 2, 3, 4] as [Int32] { history.record(pid) }
        #expect(history.recent(excluding: 999) == [4, 3, 2])
    }
}
