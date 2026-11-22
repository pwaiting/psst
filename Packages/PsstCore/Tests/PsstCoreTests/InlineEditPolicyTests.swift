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
}
