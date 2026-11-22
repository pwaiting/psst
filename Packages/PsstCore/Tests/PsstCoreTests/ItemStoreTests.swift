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

    // MARK: - Nothing leaves the list without an explicit action

    /// Regression guard for the milestone 3 report of items "vanishing" from the
    /// panel. At the data layer, only complete() and drop() end an item; time
    /// passing, nudges, escalation, snooze expiry, saving and relaunching never do.
    @Test func activeItemsStayActiveUntilExplicitlyResolved() throws {
        let storage = InMemoryItemStorage()
        var store = try makeStore(storage)
        let normal = try #require(store.add(title: "normal"))
        let alert = try #require(store.add(title: "alert", priority: .alert))
        let urgent = try #require(store.add(title: "urgent", priority: .urgent))
        let snoozed = try #require(store.add(title: "snoozed", priority: .urgent))
        try store.snooze(snoozed.id, until: current.addingTimeInterval(3600))
        let ids = [normal.id, alert.id, urgent.id, snoozed.id]

        for step in 0..<200 {  // about 33 hours of nudges, in 10-minute steps
            store.processDueNudges()
            _ = store.pendingCarryover()
            advance(minutes: 10)
            if step % 50 == 0 { store = try makeStore(storage) }  // relaunch now and then
            for id in ids {
                #expect(store.item(id: id)?.status == .active, "item \(id) at step \(step)")
            }
        }
        #expect(storage.saved?.items.allSatisfy { $0.status == .active } == true)

        store.complete(normal.id)
        #expect(store.item(id: normal.id)?.status == .done)
    }

    // MARK: - Reopen (undo Done)

    @Test func reopenRestoresAResolvedItem() throws {
        let storage = InMemoryItemStorage()
        let store = try makeStore(storage)
        let item = try #require(store.add(title: "x", priority: .urgent))
        store.complete(item.id)
        #expect(store.visibleItems().isEmpty)

        store.reopen(item.id)
        #expect(store.visibleItems().map(\.id) == [item.id])
        #expect(store.item(id: item.id)?.resolvedAt == nil)
        #expect(storage.saved?.items.first?.status == .active)
    }

    // MARK: - Editing

    @Test func renameSavesImmediately() throws {
        let storage = InMemoryItemStorage()
        let store = try makeStore(storage)
        let item = try #require(store.add(title: "old"))
        #expect(store.rename(item.id, to: "new text"))
        #expect(store.item(id: item.id)?.title == "new text")
        #expect(storage.saved?.items.first?.title == "new text")
    }

    @Test func blankRenameIsRejectedAndKeepsTheOriginal() throws {
        let storage = InMemoryItemStorage()
        let store = try makeStore(storage)
        let item = try #require(store.add(title: "keep me"))
        #expect(!store.rename(item.id, to: ""))
        #expect(!store.rename(item.id, to: "  \n "))
        #expect(store.item(id: item.id)?.title == "keep me")
        #expect(storage.saved?.items.first?.title == "keep me")
    }

    @Test func renameOfUnknownItemIsRejected() throws {
        let store = try makeStore()
        #expect(!store.rename(UUID(), to: "x"))
    }

    @Test func renameKeepsEverythingElse() throws {
        let store = try makeStore()
        let item = try #require(store.add(title: "a", priority: .urgent))
        advance(minutes: 10)
        store.processDueNudges()
        let before = try #require(store.item(id: item.id))
        #expect(before.lastNudgedAt != nil)
        store.rename(item.id, to: "b")
        var expected = before
        expected.title = "b"
        #expect(store.item(id: item.id) == expected)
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
        #expect(store.processDueNudges().isEmpty, "capture is a silent confirmation, not a nudge")
        advance(minutes: 30)
        #expect(store.processDueNudges().count == 1)
        #expect(storage.saved?.items.first?.lastNudgedAt == current)
    }

    /// Runs `count` nudges at `interval` minutes apart (the first one interval after now).
    func nudgeRepeatedly(_ store: ItemStore, count: Int, every interval: Double) {
        for _ in 0..<count {
            advance(minutes: interval)
            store.processDueNudges()
        }
    }

    @Test func promotionHappensThroughTheStore() throws {
        let store = try makeStore()
        let item = try #require(store.add(title: "x", priority: .alert))
        nudgeRepeatedly(store, count: 3, every: 30)
        #expect(store.item(id: item.id)?.priority == .alert)
        nudgeRepeatedly(store, count: 1, every: 30)
        #expect(store.item(id: item.id)?.priority == .urgent)
        #expect(store.item(id: item.id)?.ignoredNudges == 0)
    }

    @Test func changingPriorityResetsIgnoreCount() throws {
        let store = try makeStore()
        let item = try #require(store.add(title: "x", priority: .alert))
        nudgeRepeatedly(store, count: 3, every: 30)
        #expect(store.item(id: item.id)?.ignoredNudges == 2)
        store.setPriority(item.id, to: .alert)  // no change, no reset
        #expect(store.item(id: item.id)?.ignoredNudges == 2)
        store.setPriority(item.id, to: .normal)
        #expect(store.item(id: item.id)?.ignoredNudges == 0)
    }

    // MARK: - Got it, Snooze, Undo and priority changes

    @Test func gotItQuietsTheMarkButNeverResetsTheCount() throws {
        let store = try makeStore()
        let item = try #require(store.add(title: "x", priority: .alert))
        nudgeRepeatedly(store, count: 2, every: 30)
        #expect(store.item(id: item.id)?.showsAwaitingMark == true)
        #expect(store.item(id: item.id)?.ignoredNudges == 1)

        store.gotIt(item.id)
        let quieted = try #require(store.item(id: item.id))
        #expect(quieted.showsAwaitingMark == false)
        #expect(quieted.ignoredNudges == 1, "Got it doesn't answer the nudge")
        #expect(quieted.awaitingAcknowledgement)
        #expect(quieted.gotItAt == current)
    }

    @Test func pressingGotItOnEveryNudgeStillPromotesTheAlert() throws {
        let storage = InMemoryItemStorage()
        let store = try makeStore(storage)
        let item = try #require(store.add(title: "x", priority: .alert))
        for _ in 0..<4 {
            advance(minutes: 30)
            store.processDueNudges()
            store.gotIt(item.id)
        }
        #expect(store.item(id: item.id)?.priority == .urgent)
        #expect(storage.saved?.items.first?.priority == .urgent)
    }

    @Test func gotItDoesNothingForUrgentNormalOrUnnudgedItems() throws {
        let storage = InMemoryItemStorage()
        let store = try makeStore(storage)
        let urgent = try #require(store.add(title: "u", priority: .urgent))
        let normal = try #require(store.add(title: "n"))
        let fresh = try #require(store.add(title: "a", priority: .alert))
        advance(minutes: 10)
        store.processDueNudges()  // only the Urgent is due

        let before = storage.saved
        for id in [urgent.id, normal.id, fresh.id] { store.gotIt(id) }
        #expect(store.item(id: urgent.id)?.gotItAt == nil)
        #expect(store.item(id: urgent.id)?.showsAwaitingMark == true, "no one-click dismiss")
        #expect(store.item(id: normal.id)?.gotItAt == nil)
        #expect(store.item(id: fresh.id)?.gotItAt == nil)
        #expect(storage.saved == before, "a no-op must not even write")
    }

    @Test func snoozeResetsEscalationAndKeepsAPromotedAlertUrgent() throws {
        let store = try makeStore()
        let item = try #require(store.add(title: "x", priority: .alert))
        nudgeRepeatedly(store, count: 4, every: 30)  // promoted at the 4th
        nudgeRepeatedly(store, count: 3, every: 10)  // three ignored Urgent nudges
        let escalated = try #require(store.item(id: item.id))
        #expect(escalated.priority == .urgent)
        #expect(NudgeScheduler.intensity(for: escalated, settings: store.settings) == .escalated)

        try store.snooze(item.id, until: current.addingTimeInterval(3600))
        let snoozed = try #require(store.item(id: item.id))
        #expect(snoozed.priority == .urgent, "a snooze never reverts a promotion")
        #expect(snoozed.ignoredNudges == 0)
        #expect(NudgeScheduler.intensity(for: snoozed, settings: store.settings) == .standard)
    }

    @Test func raisingAnOldItemsPriorityStartsAFreshClock() throws {
        let store = try makeStore()
        let item = try #require(store.add(title: "old thought"))
        advance(days: 3)
        store.setPriority(item.id, to: .alert)
        #expect(store.processDueNudges().isEmpty, "no instant nudge for a three-day-old item")
        advance(minutes: 29)
        #expect(store.processDueNudges().isEmpty)
        advance(minutes: 1)
        #expect(store.processDueNudges().count == 1)
    }

    @Test func undoStartsAFreshClockAndClearsTheCount() throws {
        let store = try makeStore()
        let item = try #require(store.add(title: "x", priority: .urgent))
        nudgeRepeatedly(store, count: 3, every: 10)
        #expect(store.item(id: item.id)?.ignoredNudges == 2)
        advance(minutes: 120)
        store.complete(item.id)
        advance(minutes: 5)
        store.reopen(item.id)

        let reopened = try #require(store.item(id: item.id))
        #expect(reopened.ignoredNudges == 0)
        #expect(reopened.awaitingAcknowledgement == false)
        #expect(store.processDueNudges().isEmpty, "no nudge the instant Undo brings it back")
        advance(minutes: 10)
        #expect(store.processDueNudges().count == 1)
    }

    @Test func heldNudgesThroughTheStoreChangeAndSaveNothing() throws {
        let storage = InMemoryItemStorage()
        let store = try makeStore(storage)
        let item = try #require(store.add(title: "x", priority: .alert))
        advance(minutes: 30)
        let savedBefore = storage.saved
        let itemBefore = store.item(id: item.id)

        #expect(store.processDueNudges(NudgeContext(deferring: [.alert])).isEmpty)
        #expect(store.nextNudgeDate(context: NudgeContext(deferring: [.alert])) == nil)
        #expect(store.item(id: item.id) == itemBefore)
        #expect(storage.saved == savedBefore, "a held pass must not write")

        let nudges = store.processDueNudges(NudgeContext(forgiving: [item.id]))
        #expect(nudges.map(\.itemID) == [item.id])
        #expect(nudges.first?.uncounted == true)
        #expect(storage.saved?.items.first?.lastNudgedAt == current)
    }

    @Test func aBackwardsClockChangeIsRepairedAndSaved() throws {
        let storage = InMemoryItemStorage()
        let store = try makeStore(storage)
        _ = try #require(store.add(title: "x", priority: .alert))
        advance(minutes: 30)
        #expect(store.processDueNudges().count == 1)

        advance(minutes: -60)  // the user set the clock back an hour
        #expect(store.processDueNudges().isEmpty)
        #expect(storage.saved?.items.first?.lastNudgedAt == current, "the repair is saved")
        advance(minutes: 29)
        #expect(store.processDueNudges().isEmpty)
        advance(minutes: 1)
        #expect(store.processDueNudges().count == 1)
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

    // MARK: - Save observers

    @Test func saveObserversRunOnEverySuccessfulSaveWithTheSavedDocument() throws {
        let store = try makeStore()
        var seen: [[String]] = []
        store.observeSaves { seen.append($0.items.map(\.title)) }

        let item = try #require(store.add(title: "one"))
        store.rename(item.id, to: "uno")

        #expect(seen == [["one"], ["uno"]])
    }

    @Test func saveObserversDoNotRunAfterAFailedSaveButDoOnTheRetry() throws {
        let storage = InMemoryItemStorage()
        let store = try makeStore(storage)
        var calls = 0
        store.observeSaves { _ in calls += 1 }

        storage.failSaves = true
        store.add(title: "x")
        #expect(calls == 0)

        storage.failSaves = false
        store.retrySave()
        #expect(calls == 1)
    }
}
