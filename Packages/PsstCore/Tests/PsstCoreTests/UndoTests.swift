import Foundation
import Testing
@testable import PsstCore

/// Undo after Done puts the item back exactly as it was.
@MainActor
@Suite final class UndoTests {
    var current = Date(timeIntervalSince1970: 1_700_000_000)

    func makeStore(_ storage: ItemStorage = InMemoryItemStorage()) throws -> ItemStore {
        try ItemStore(storage: storage, now: { [unowned self] in self.current })
    }

    func advance(minutes: Double) { current = current.addingTimeInterval(minutes * 60) }

    @Test func undoOnASnoozedItemKeepsItsOriginalWakeTime() throws {
        let store = try makeStore()
        let item = try #require(store.add(title: "x", priority: .alert))
        let wake = current.addingTimeInterval(6 * 86_400)
        try store.snooze(item.id, until: wake)
        let before = try #require(store.item(id: item.id))

        store.complete(item.id)
        advance(minutes: 0.1)
        store.undoResolve(restoring: before)

        let after = try #require(store.item(id: item.id))
        #expect(after == before)
        #expect(after.snoozedUntil == wake)
        #expect(store.snoozedItems().map(\.id) == [item.id])
        #expect(store.visibleItems().isEmpty)
        advance(minutes: 60)
        #expect(store.processDueNudges().isEmpty, "still snoozed, no nudge")
    }

    @Test func undoKeepsEscalationAndTheWaitingMark() throws {
        let store = try makeStore()
        let item = try #require(store.add(title: "x", priority: .urgent))
        for _ in 0..<4 {
            advance(minutes: 10)
            store.processDueNudges()
        }
        let before = try #require(store.item(id: item.id))
        #expect(before.ignoredNudges == 3)

        store.complete(item.id)
        store.undoResolve(restoring: before)
        #expect(store.item(id: item.id) == before)
        #expect(NudgeScheduler.intensity(for: before, settings: store.settings) == .escalated)
    }

    @Test func undoOfAnOverdueItemStartsAFreshClockInsteadOfNudgingAtOnce() throws {
        let store = try makeStore()
        let item = try #require(store.add(title: "x", priority: .urgent))
        advance(minutes: 25)  // overdue, never processed (say, held)
        let before = try #require(store.item(id: item.id))
        store.complete(item.id)
        store.undoResolve(restoring: before)

        #expect(store.processDueNudges().isEmpty)
        advance(minutes: 10)
        #expect(store.processDueNudges().count == 1)
    }

    @Test func undoKeepsTextEditedMeanwhileAndIsSaved() throws {
        let storage = InMemoryItemStorage()
        let store = try makeStore(storage)
        let item = try #require(store.add(title: "old"))
        let before = try #require(store.item(id: item.id))
        store.complete(item.id)
        store.rename(item.id, to: "new")
        store.undoResolve(restoring: before)
        #expect(storage.saved?.items.first?.title == "new")
        #expect(storage.saved?.items.first?.status == .active)
    }

    @Test func undoDoesNothingForAnActiveItemOrAnUnknownOne() throws {
        let store = try makeStore()
        let item = try #require(store.add(title: "x"))
        var stale = try #require(store.item(id: item.id))
        stale.priority = .urgent
        store.undoResolve(restoring: stale)
        #expect(store.item(id: item.id)?.priority == .normal, "an active item is never overwritten")

        let stranger = PsstItem(title: "y", createdAt: current)
        store.undoResolve(restoring: stranger)
        #expect(store.items.count == 1)
    }

    @Test func gotItStampedInTheFutureIsRepairedWhenTheClockGoesBack() throws {
        let store = try makeStore()
        let item = try #require(store.add(title: "x", priority: .alert))
        advance(minutes: 30)
        store.processDueNudges()
        store.gotIt(item.id)
        advance(minutes: -20)  // clock set back
        store.repairClocks()
        let repaired = try #require(store.item(id: item.id))
        #expect(repaired.gotItAt == current)
        advance(minutes: 30)
        store.processDueNudges()
        #expect(store.item(id: item.id)?.showsAwaitingMark == true, "the next nudge shows its mark")
    }
}
