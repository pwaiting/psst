import Foundation
import Testing
@testable import PsstCore

/// Milestone 10: Start, check-in, first step.
@MainActor
@Suite final class StartTests {
    var current = Date(timeIntervalSince1970: 1_700_000_000)

    func makeStore(_ storage: ItemStorage = InMemoryItemStorage()) throws -> ItemStore {
        try ItemStore(storage: storage, now: { [unowned self] in self.current })
    }

    func advance(minutes: Double) { current = current.addingTimeInterval(minutes * 60) }

    func cues(_ store: ItemStore, _ id: PsstItem.ID) -> NudgeCues {
        NudgeCues(item: store.item(id: id)!, settings: store.settings, now: current)
    }

    @Test func startPausesNudgesForTheBlockThenChecksIn() throws {
        let store = try makeStore()
        let item = try #require(store.add(title: "taxes", priority: .urgent))
        #expect(cues(store, item.id).offersStart)
        advance(minutes: 10)
        store.processDueNudges()
        store.start(item.id, minutes: 25)
        #expect(cues(store, item.id).focusing)
        #expect(!cues(store, item.id).offersStart)
        #expect(cues(store, item.id).pulse == .none, "starting answers the nudge")

        advance(minutes: 24)
        #expect(store.processDueNudges().isEmpty, "no Urgent repeats during the block")
        advance(minutes: 1)
        #expect(store.processDueNudges().map(\.itemID) == [item.id], "the check-in nudge")
        #expect(cues(store, item.id).checkIn)
    }

    @Test func moreTimeExtendsTheBlock() throws {
        let store = try makeStore()
        let item = try #require(store.add(title: "x", priority: .alert))
        store.start(item.id, minutes: 25)
        advance(minutes: 25)
        store.processDueNudges()
        store.moreTime(item.id, minutes: 10)
        #expect(cues(store, item.id).focusing)
        advance(minutes: 9)
        #expect(store.processDueNudges().isEmpty)
        advance(minutes: 1)
        #expect(store.processDueNudges().count == 1)
    }

    @Test func stuckEndsTheBlockAndOffersTheRethink() throws {
        let store = try makeStore()
        let item = try #require(store.add(title: "x", priority: .alert))
        store.start(item.id, minutes: 25)
        advance(minutes: 25)
        store.processDueNudges()
        store.stuck(item.id)
        let after = try #require(store.item(id: item.id))
        #expect(after.focusUntil == nil)
        #expect(after.offersRethink)
        #expect(store.processDueNudges().isEmpty, "no instant nudge")
        store.setFirstStep(item.id, to: "open the folder")
        #expect(store.item(id: item.id)?.offersRethink == false, "a first step answers being stuck")
    }

    @Test func doneEndsTheBlock() throws {
        let store = try makeStore()
        let item = try #require(store.add(title: "x", priority: .alert))
        store.start(item.id, minutes: 25)
        store.complete(item.id)
        #expect(store.item(id: item.id)?.focusUntil == nil)
    }

    @Test func oneBlockAtATime() throws {
        let store = try makeStore()
        let a = try #require(store.add(title: "a", priority: .alert))
        let b = try #require(store.add(title: "b", priority: .alert))
        store.start(a.id, minutes: 25)
        store.start(b.id, minutes: 25)
        #expect(store.item(id: a.id)?.focusUntil == nil)
        #expect(store.item(id: b.id)?.focusUntil != nil)
    }

    @Test func snoozeAndPriorityChangeEndTheBlock() throws {
        let store = try makeStore()
        let item = try #require(store.add(title: "x", priority: .alert))
        store.start(item.id, minutes: 25)
        try store.snooze(item.id, until: current.addingTimeInterval(600))
        #expect(store.item(id: item.id)?.focusUntil == nil)
        store.start(item.id, minutes: 25)
        store.setPriority(item.id, to: .urgent)
        #expect(store.item(id: item.id)?.focusUntil == nil)
    }

    @Test func stopFocusRestartsTheClock() throws {
        let store = try makeStore()
        let item = try #require(store.add(title: "x", priority: .alert))
        advance(minutes: 40)
        store.start(item.id, minutes: 25)
        store.stopFocus(item.id)
        #expect(store.processDueNudges().isEmpty)
        advance(minutes: 30)
        #expect(store.processDueNudges().count == 1)
    }

    @Test func normalItemsDoNotOfferStart() throws {
        let store = try makeStore()
        let item = try #require(store.add(title: "x"))
        #expect(!cues(store, item.id).offersStart)
    }

    @Test func firstStepIsTrimmedBlankClearsAndItSurvivesRelaunchAndRepeats() throws {
        let storage = InMemoryItemStorage()
        let store = try makeStore(storage)
        let item = try #require(store.add(title: "taxes", dueAt: current))
        store.setFirstStep(item.id, to: "  open the tax folder \n")
        #expect(store.item(id: item.id)?.firstStep == "open the tax folder")
        #expect(try makeStore(storage).item(id: item.id)?.firstStep == "open the tax folder")
        store.setRepeat(item.id, to: .daily)
        #expect(store.complete(item.id)?.firstStep == "open the tax folder")
        store.setFirstStep(item.id, to: "   ")
        #expect(store.item(id: item.id)?.firstStep == nil)
    }

    @Test func focusLengthIsASetting() {
        #expect(AppSettings().focusMinutes == 25)
        var s = AppSettings()
        s.focusMinutes = 1
        #expect(s.normalized().focusMinutes == 5)
    }
}
