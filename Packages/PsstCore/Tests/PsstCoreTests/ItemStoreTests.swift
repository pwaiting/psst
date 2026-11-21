import Foundation
import Testing
@testable import PsstCore

@MainActor
@Suite final class ItemStoreTests {
    var current = Date(timeIntervalSince1970: 1_700_000_000)
    let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    func makeStore(_ storage: ItemStorage = InMemoryItemStorage()) throws -> ItemStore {
        try ItemStore(storage: storage, calendar: calendar, now: { [unowned self] in self.current })
    }

    func advance(minutes: Double) { current = current.addingTimeInterval(minutes * 60) }
    func advance(days: Double) { current = current.addingTimeInterval(days * 86_400) }

    // MARK: - Capture and persistence

    @Test func everyChangeIsSavedImmediately() throws {
        let storage = InMemoryItemStorage()
        let store = try makeStore(storage)

        let item = try #require(store.add(title: "Buy milk"))
        #expect(storage.saved?.items.map(\.title) == ["Buy milk"])

        store.setPriority(item.id, to: .alert)
        #expect(storage.saved?.items.first?.priority == .alert)

        store.complete(item.id)
        #expect(storage.saved?.items.first?.status == .done)
    }

    @Test func blankCaptureIsRejectedButTextIsOtherwiseKeptVerbatim() throws {
        let store = try makeStore()
        #expect(store.add(title: "   \n") == nil)
        let item = try #require(store.add(title: "  keep my spacing  "))
        #expect(item.title == "  keep my spacing  ")
    }

    @Test func itemsSurviveRelaunch() throws {
        let storage = InMemoryItemStorage()
        let first = try makeStore(storage)
        first.add(title: "one", priority: .urgent)
        first.add(title: "two")

        let second = try makeStore(storage)
        #expect(second.items.map(\.title) == ["one", "two"])
    }

    @Test func droppedAndDoneItemsAreKeptInTheFile() throws {
        let storage = InMemoryItemStorage()
        let store = try makeStore(storage)
        let a = try #require(store.add(title: "a"))
        let b = try #require(store.add(title: "b"))
        store.drop(a.id)
        store.complete(b.id)

        #expect(storage.saved?.items.count == 2)
        #expect(storage.saved?.items.map(\.status) == [.dropped, .done])
        #expect(store.visibleItems().isEmpty)
    }

    @Test func failedSaveKeepsChangeInMemoryAndRetriesOnNextChange() throws {
        let storage = InMemoryItemStorage()
        let store = try makeStore(storage)
        storage.failSaves = true

        store.add(title: "important")
        #expect(store.lastSaveError != nil)
        #expect(store.items.count == 1)
        #expect(storage.saved == nil)

        storage.failSaves = false
        store.add(title: "next")
        #expect(store.lastSaveError == nil)
        #expect(storage.saved?.items.map(\.title) == ["important", "next"])
    }

    // MARK: - Ordering

    @Test func visibleItemsAreOrderedByPriorityThenAge() throws {
        let store = try makeStore()
        store.add(title: "normal old")
        advance(minutes: 1)
        store.add(title: "urgent", priority: .urgent)
        advance(minutes: 1)
        store.add(title: "alert", priority: .alert)
        advance(minutes: 1)
        store.add(title: "normal new")

        #expect(store.visibleItems().map(\.title) == ["urgent", "alert", "normal old", "normal new"])
    }

    // MARK: - Snooze

    @Test func snoozeRequiresAFutureTime() throws {
        let store = try makeStore()
        let item = try #require(store.add(title: "x", priority: .urgent))
        #expect(throws: SnoozeError.timeNotInFuture) { try store.snooze(item.id, until: current) }
        #expect(throws: SnoozeError.timeNotInFuture) {
            try store.snooze(item.id, until: current.addingTimeInterval(-60))
        }
        #expect(store.visibleItems().contains { $0.id == item.id })
    }

    @Test func snoozeHidesItemThenItNudgesAgain() throws {
        let store = try makeStore()
        let item = try #require(store.add(title: "x", priority: .urgent))
        store.processDueNudges()

        try store.snooze(item.id, until: current.addingTimeInterval(3600))
        #expect(store.visibleItems().isEmpty)
        #expect(store.snoozedItems().map(\.id) == [item.id])

        advance(minutes: 30)
        #expect(store.processDueNudges().isEmpty)

        advance(minutes: 30)
        #expect(store.processDueNudges().map(\.itemID) == [item.id])
        #expect(store.visibleItems().map(\.id) == [item.id])
    }

    // MARK: - Nudges

    @Test func dueNudgesArePersisted() throws {
        let storage = InMemoryItemStorage()
        let store = try makeStore(storage)
        store.add(title: "x", priority: .alert)
        store.processDueNudges()
        #expect(storage.saved?.items.first?.lastNudgedAt != nil)
    }

    @Test func escalationHappensThroughTheStore() throws {
        let store = try makeStore()
        let item = try #require(store.add(title: "x", priority: .alert))
        for _ in 0..<4 {
            store.processDueNudges()
            advance(minutes: 30)
        }
        #expect(store.item(id: item.id)?.priority == .urgent)
    }

    @Test func changingPriorityResetsIgnoreCount() throws {
        let store = try makeStore()
        let item = try #require(store.add(title: "x", priority: .alert))
        for _ in 0..<3 {
            store.processDueNudges()
            advance(minutes: 30)
        }
        #expect(store.item(id: item.id)?.ignoredNudges == 2)
        store.setPriority(item.id, to: .alert)  // no change, no reset
        #expect(store.item(id: item.id)?.ignoredNudges == 2)
        store.setPriority(item.id, to: .normal)
        #expect(store.item(id: item.id)?.ignoredNudges == 0)
    }

    // MARK: - Morning carryover

    @Test func nothingToCarryOverOnFirstLaunch() throws {
        let store = try makeStore()
        #expect(store.pendingCarryover().isEmpty)
    }

    @Test func carryoverListsYesterdaysUnfinishedItemsOnly() throws {
        let store = try makeStore()
        let open = try #require(store.add(title: "open"))
        let done = try #require(store.add(title: "done"))
        let dropped = try #require(store.add(title: "dropped"))
        store.complete(done.id)
        store.drop(dropped.id)

        #expect(store.pendingCarryover().isEmpty, "same day: nothing yet")

        advance(days: 1)
        let newToday = try #require(store.add(title: "added today"))
        #expect(store.pendingCarryover().map(\.id) == [open.id])
        #expect(!store.pendingCarryover().contains { $0.id == newToday.id })
    }

    @Test func carryoverActionsAndCompletion() throws {
        let store = try makeStore()
        let keep = try #require(store.add(title: "keep"))
        let drop = try #require(store.add(title: "drop"))
        let later = try #require(store.add(title: "later"))
        advance(days: 1)

        #expect(store.pendingCarryover().count == 3)
        store.drop(drop.id)
        try store.carryoverLater(later.id, until: current.addingTimeInterval(4 * 3600))
        #expect(store.pendingCarryover().map(\.id) == [keep.id])

        store.completeCarryover()
        #expect(store.pendingCarryover().isEmpty, "not shown twice in one day")

        // The kept item is offered again the next morning.
        advance(days: 1)
        #expect(store.pendingCarryover().contains { $0.id == keep.id })
    }

    @Test func carryoverCompletionSurvivesRelaunch() throws {
        let storage = InMemoryItemStorage()
        let first = try makeStore(storage)
        first.add(title: "x")
        advance(days: 1)
        #expect(first.pendingCarryover().count == 1)
        first.completeCarryover()

        let second = try makeStore(storage)
        #expect(second.pendingCarryover().isEmpty)
    }
}
