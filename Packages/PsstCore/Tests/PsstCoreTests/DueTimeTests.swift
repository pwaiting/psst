import Foundation
import Testing
@testable import PsstCore

/// Milestone 8: due times from natural-language capture.
@MainActor
@Suite final class DueTimeTests {
    var current: Date
    let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()
    let itemStorage = InMemoryItemStorage()
    let draftStorage = InMemoryDraftStorage()

    init() {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        current = c.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 10, minute: 30))!
    }

    func makeStore() throws -> ItemStore {
        try ItemStore(storage: itemStorage, calendar: calendar, now: { [unowned self] in self.current })
    }

    func advance(minutes: Double) { current = current.addingTimeInterval(minutes * 60) }

    @Test func aDueItemWaitsOutOfSightThenNudgesAtItsTime() throws {
        let store = try makeStore()
        let item = try #require(store.add(title: "dentist", priority: .alert, dueAt: current.addingTimeInterval(3 * 3600)))
        #expect(store.visibleItems().isEmpty)
        #expect(store.snoozedItems().map(\.id) == [item.id], "listed with the waiting items")

        advance(minutes: 60)
        #expect(store.processDueNudges().isEmpty, "no usual 30-minute nudge before the due time")
        advance(minutes: 119)
        #expect(store.processDueNudges().isEmpty)
        advance(minutes: 1)
        #expect(store.processDueNudges().map(\.itemID) == [item.id])
        #expect(store.visibleItems().map(\.id) == [item.id])
        advance(minutes: 30)
        #expect(store.processDueNudges().count == 1, "then repeats as usual")
    }

    @Test func aDueTimeSoonerThanTheFirstIntervalComesFirst() throws {
        let store = try makeStore()
        let item = try #require(store.add(title: "tea", priority: .alert, dueAt: current.addingTimeInterval(5 * 60)))
        advance(minutes: 5)
        #expect(store.processDueNudges().map(\.itemID) == [item.id])
    }

    @Test func wakeNowBringsADueItemForward() throws {
        let store = try makeStore()
        let item = try #require(store.add(title: "x", priority: .urgent, dueAt: current.addingTimeInterval(86_400)))
        store.wakeNow(item.id)
        #expect(store.visibleItems().map(\.id) == [item.id])
        #expect(store.processDueNudges().map(\.itemID) == [item.id])
    }

    @Test func aScheduledItemIsNotInTheMorningReview() throws {
        let store = try makeStore()
        store.add(title: "later today", dueAt: current.addingTimeInterval(86_400 + 3600 * 5))
        current = current.addingTimeInterval(86_400)
        #expect(store.morningReview() == nil)
    }

    @Test func dueTimesSurviveARelaunchAndOldFilesStillOpen() throws {
        let store = try makeStore()
        let due = current.addingTimeInterval(7200)
        let item = try #require(store.add(title: "x", priority: .alert, dueAt: due))
        let again = try makeStore()
        #expect(again.item(id: item.id)?.dueAt == due)
    }

    // MARK: - Quick capture

    @Test func captureReadsTheDateStripsItAndMakesANormalItemAnAlert() throws {
        let store = try makeStore()
        let capture = QuickCapture(store: store, draftStorage: draftStorage, calendar: calendar)
        capture.setText("call the dentist tomorrow at 2pm")
        #expect(capture.parsed?.phrase == "tomorrow at 2pm")
        #expect(capture.effectivePriority == .alert)
        #expect(capture.effectiveTitle == "call the dentist")

        guard case .saved(let item) = capture.submit() else {
            Issue.record("not saved"); return
        }
        #expect(item.title == "call the dentist")
        #expect(item.priority == .alert)
        #expect(item.dueAt == calendar.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 14)))
        #expect(!capture.hasDraft)
    }

    @Test func aChosenPriorityIsKept() throws {
        let store = try makeStore()
        let capture = QuickCapture(store: store, draftStorage: draftStorage, calendar: calendar)
        capture.setText("pay rent friday")
        capture.setPriority(.urgent)
        #expect(capture.effectivePriority == .urgent)
    }

    @Test func keepAsTypedSavesTheTextVerbatimWithNoDate() throws {
        let store = try makeStore()
        let capture = QuickCapture(store: store, draftStorage: draftStorage, calendar: calendar)
        capture.setText("read The Day After Tomorrow at 2pm")
        capture.readsDates = false
        #expect(capture.parsed == nil)
        guard case .saved(let item) = capture.submit() else {
            Issue.record("not saved"); return
        }
        #expect(item.title == "read The Day After Tomorrow at 2pm")
        #expect(item.dueAt == nil)
        #expect(item.priority == .normal)
        #expect(capture.readsDates, "on again for the next capture")
    }

    @Test func aFailedSaveKeepsTheTypedTextAndRetryDoesNotDuplicate() throws {
        let store = try makeStore()
        let capture = QuickCapture(store: store, draftStorage: draftStorage, calendar: calendar)
        capture.setText("call Sam tomorrow")
        itemStorage.failSaves = true
        #expect(capture.submit() == .saveFailed)
        #expect(capture.draft.text == "call Sam tomorrow", "the words as typed are kept")
        itemStorage.failSaves = false
        guard case .saved = capture.submit() else {
            Issue.record("not saved"); return
        }
        #expect(store.items.count == 1)
        #expect(store.items.first?.title == "call Sam")
        #expect(!capture.hasDraft)
    }
}
