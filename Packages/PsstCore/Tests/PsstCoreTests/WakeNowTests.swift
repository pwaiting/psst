import Foundation
import Testing
@testable import PsstCore

/// "Wake now" in the snoozed list: ends a snooze early, exactly like it ending
/// by itself, and loses nothing if the save fails (Principle #1).
@MainActor
@Suite final class WakeNowTests {
    var current = Date(timeIntervalSince1970: 1_700_000_000)
    let storage = InMemoryItemStorage()

    func makeStore() throws -> ItemStore {
        try ItemStore(storage: storage, now: { [unowned self] in self.current })
    }

    func advance(minutes: Double) { current = current.addingTimeInterval(minutes * 60) }

    /// An item of `priority`, snoozed for `minutes`.
    func snoozed(_ store: ItemStore, _ priority: Priority = .alert, minutes: Double = 6 * 24 * 60) throws -> PsstItem.ID {
        let id = try #require(store.add(title: "x", priority: priority)).id
        try store.snooze(id, until: current.addingTimeInterval(minutes * 60))
        return id
    }

    // MARK: - It ends the snooze and the item nudges once

    @Test func wakeNowPersistsAndBringsTheItemBack() throws {
        let store = try makeStore()
        let id = try snoozed(store)
        #expect(store.snoozedItems().map(\.id) == [id])
        #expect(store.visibleItems().isEmpty)

        store.wakeNow(id)

        #expect(store.snoozedItems().isEmpty)
        #expect(store.visibleItems().map(\.id) == [id])
        #expect(store.item(id: id)?.snoozedUntil == current, "the snooze ends now")
        let onDisk = try #require(storage.saved?.items.first { $0.id == id })
        #expect(onDisk.snoozedUntil == current, "saved through the normal path")
        #expect(store.lastSaveError == nil)
    }

    @Test func theWokenItemIsDueAndTheNextRunNudgesItExactlyOnce() throws {
        let store = try makeStore()
        let id = try snoozed(store)
        advance(minutes: 5)
        #expect(store.processDueNudges().isEmpty, "still snoozed until woken")

        advance(minutes: 5)
        store.wakeNow(id)
        #expect(store.dueItems().map(\.id) == [id])
        #expect(store.nextNudgeDate() == current)

        let nudges = store.processDueNudges()
        #expect(nudges.map(\.itemID) == [id])
        #expect(nudges.first?.wasLate == false)
        #expect(store.item(id: id)?.snoozedUntil == nil)
        #expect(store.item(id: id)?.showsAwaitingMark == true)
        #expect(store.processDueNudges().isEmpty, "once, not again")
        advance(minutes: 30)
        #expect(store.processDueNudges().count == 1, "then it repeats from there")
    }

    @Test func throughTheEngineItNudgesOnTheNextRunWithOneSound() throws {
        let store = try makeStore()
        let id = try snoozed(store, .urgent)
        let idle = AlwaysPresent()
        let engine = NudgeEngine(store: store, idleSource: idle)
        advance(minutes: 1)
        #expect(engine.run() == .idle)

        store.wakeNow(id)
        let run = engine.run()
        #expect(run.nudges.map(\.itemID) == [id])
        #expect(run.plan.sound == .urgent)
    }

    @Test func wakingAnEscalatedUrgentStillStartsFromStandardVolume() throws {
        let store = try makeStore()
        let id = try #require(store.add(title: "u", priority: .urgent)).id
        for _ in 0..<4 {
            advance(minutes: 10)
            store.processDueNudges()
        }
        #expect(NudgeScheduler.intensity(for: try #require(store.item(id: id)), settings: store.settings) == .escalated)
        try store.snooze(id, until: current.addingTimeInterval(3600))
        store.wakeNow(id)
        let nudge = try #require(store.processDueNudges().first)
        #expect(nudge.intensity == .standard, "the snooze was an answer; waking early doesn't undo it")
        #expect(store.item(id: id)?.ignoredNudges == 0)
    }

    @Test func aPromotedAlertStaysUrgentThroughSnoozeAndWake() throws {
        let store = try makeStore()
        let id = try #require(store.add(title: "a", priority: .alert)).id
        for _ in 0..<4 {
            advance(minutes: 30)
            store.processDueNudges()
        }
        #expect(store.item(id: id)?.priority == .urgent)
        try store.snooze(id, until: current.addingTimeInterval(3600))
        store.wakeNow(id)
        #expect(store.item(id: id)?.priority == .urgent)
        #expect(store.processDueNudges().first?.priority == .urgent)
    }

    @Test func aNormalItemJustReappears() throws {
        let store = try makeStore()
        let id = try snoozed(store, .normal)
        store.wakeNow(id)
        #expect(store.visibleItems().map(\.id) == [id])
        #expect(store.snoozedItems().isEmpty)
        advance(minutes: 24 * 60)
        #expect(store.processDueNudges().isEmpty, "Normal items never nudge")
    }

    // MARK: - It changes nothing when there is nothing to wake

    @Test func wakeNowOnAnItemThatIsNotSnoozedChangesNothingAndWritesNothing() throws {
        let store = try makeStore()
        let id = try #require(store.add(title: "x", priority: .alert)).id
        advance(minutes: 30)
        store.processDueNudges()
        let before = store.items
        var saves = 0
        store.observeSaves { _ in saves += 1 }

        store.wakeNow(id)

        #expect(store.items == before)
        #expect(saves == 0, "nothing was written")
    }

    @Test func wakeNowOnADoneDroppedUnknownOrAlreadyWokenItemIsANoOp() throws {
        let store = try makeStore()
        let done = try snoozed(store)
        store.complete(done)
        let dropped = try snoozed(store)
        store.drop(dropped)
        let woken = try snoozed(store, minutes: 10)
        advance(minutes: 10)  // its time has arrived on its own
        let before = store.items
        var saves = 0
        store.observeSaves { _ in saves += 1 }

        store.wakeNow(done)
        store.wakeNow(dropped)
        store.wakeNow(woken)
        store.wakeNow(UUID())

        #expect(store.items == before)
        #expect(saves == 0)
        #expect(store.item(id: done)?.status == .done, "a woken Done item is still Done")
    }

    @Test func aDoneItemLoadedWithAStaleSnoozeTimeIsNotWoken() throws {
        // A file could carry a snooze time on a finished item; waking it must
        // not touch it.
        var item = PsstItem(title: "old", priority: .alert, createdAt: current)
        item.status = .done
        item.snoozedUntil = current.addingTimeInterval(3600)
        let seeded = InMemoryItemStorage(ItemDocument(items: [item], lastCarryoverDay: nil))
        let store = try ItemStore(storage: seeded, now: { [unowned self] in self.current })
        store.wakeNow(item.id)
        #expect(store.item(id: item.id) == item)
        #expect(store.snoozedItems().isEmpty, "and a Done item is never listed")
    }

    // MARK: - The list's other actions

    @Test func snoozingAgainFromTheListReplacesTheTime() throws {
        let store = try makeStore()
        let id = try snoozed(store, minutes: 6 * 24 * 60)
        let later = current.addingTimeInterval(3 * 3600)
        try store.snooze(id, until: later)
        #expect(store.item(id: id)?.snoozedUntil == later, "replaced, not added to")
        #expect(storage.saved?.items.first { $0.id == id }?.snoozedUntil == later)
        #expect(store.snoozedItems().map(\.id) == [id])
        #expect(throws: SnoozeError.timeNotInFuture) {
            try store.snooze(id, until: self.current)
        }
        #expect(store.item(id: id)?.snoozedUntil == later, "a refused time changes nothing")
    }

    @Test func doneFromTheListResolvesItAndUndoBringsItBackActive() throws {
        let store = try makeStore()
        let id = try snoozed(store)
        store.complete(id)
        #expect(store.snoozedItems().isEmpty)
        #expect(store.item(id: id)?.status == .done, "never deleted")
        #expect(store.item(id: id)?.title == "x")

        store.reopen(id)
        #expect(store.item(id: id)?.status == .active)
        #expect(store.visibleItems().map(\.id) == [id], "back, with a fresh clock")
        #expect(store.processDueNudges().isEmpty, "no nudge the instant it returns")
    }

    // MARK: - A failed save loses nothing (Principle #1)

    @Test func aFailedSaveKeepsTheWakeInMemoryLeavesTheFileAloneAndRetries() throws {
        let store = try makeStore()
        let id = try snoozed(store)
        let snoozedUntil = try #require(store.item(id: id)?.snoozedUntil)
        let onDiskBefore = try #require(storage.saved)

        storage.failSaves = true
        store.wakeNow(id)

        #expect(store.lastSaveError != nil)
        #expect(store.item(id: id)?.snoozedUntil == current, "still woken in memory")
        #expect(store.visibleItems().map(\.id) == [id])
        #expect(storage.saved == onDiskBefore, "the last good file is untouched")
        #expect(onDiskBefore.items.first { $0.id == id }?.snoozedUntil == snoozedUntil)

        #expect(store.processDueNudges().map(\.itemID) == [id], "it still nudges; nothing was lost")

        storage.failSaves = false
        store.retrySave()
        #expect(store.lastSaveError == nil)
        let saved = try #require(storage.saved?.items.first { $0.id == id })
        #expect(saved.title == "x")
        #expect(saved.snoozedUntil == nil, "the nudge cleared it, and that reached disk")
        #expect(saved.lastNudgedAt == current)
    }

    @Test func aFailedSaveOnDoneFromTheSnoozedListKeepsTheItem() throws {
        let store = try makeStore()
        let id = try snoozed(store)
        storage.failSaves = true
        store.complete(id)
        #expect(store.item(id: id)?.status == .done)
        #expect(store.lastSaveError != nil)
        storage.failSaves = false
        store.retrySave()
        #expect(storage.saved?.items.first { $0.id == id }?.status == .done)
    }
}

private struct AlwaysPresent: IdleSource {
    func sample() -> PresenceSample? { PresenceSample(screenLocked: false, idleSeconds: 0) }
}
