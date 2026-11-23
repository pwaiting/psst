import Foundation
import Testing
@testable import PsstCore

@MainActor
@Suite final class NudgeCuesTests {
    var current = Date(timeIntervalSince1970: 1_700_000_000)
    let settings = NudgeSettings()

    func store() throws -> ItemStore {
        try ItemStore(storage: InMemoryItemStorage(), now: { [unowned self] in self.current })
    }

    func cues(_ store: ItemStore, _ id: PsstItem.ID) throws -> NudgeCues {
        NudgeCues(item: try #require(store.item(id: id)), settings: store.settings, now: current)
    }

    /// Runs the scheduler once per interval for a while.
    func nudge(_ store: ItemStore, times: Int, every minutes: Double) {
        for _ in 0..<times {
            current = current.addingTimeInterval(minutes * 60)
            store.processDueNudges()
        }
    }

    @Test func aNormalItemShowsNothingAndOffersNothing() throws {
        let store = try store()
        let id = try #require(store.add(title: "n")).id
        #expect(try cues(store, id) == NudgeCues(item: try #require(store.item(id: id)), settings: settings, now: current))
        let c = try cues(store, id)
        #expect(!c.awaiting && !c.escalated && !c.promoted && !c.offersGotIt && !c.offersSnooze)
    }

    @Test func aFreshAlertOffersSnoozeButNotGotItUntilItNudges() throws {
        let store = try store()
        let id = try #require(store.add(title: "a", priority: .alert)).id
        var c = try cues(store, id)
        #expect(c.offersSnooze)
        #expect(!c.offersGotIt, "nothing to quiet yet")
        #expect(!c.awaiting)

        nudge(store, times: 1, every: 30)
        c = try cues(store, id)
        #expect(c.awaiting)
        #expect(c.offersGotIt)
    }

    @Test func gotItHidesTheMarkAndTheButtonUntilTheNextNudge() throws {
        let store = try store()
        let id = try #require(store.add(title: "a", priority: .alert)).id
        nudge(store, times: 1, every: 30)
        current = current.addingTimeInterval(5)
        store.gotIt(id)
        var c = try cues(store, id)
        #expect(!c.awaiting)
        #expect(!c.offersGotIt)
        #expect(store.item(id: id)?.ignoredNudges == 0)

        nudge(store, times: 1, every: 30)
        c = try cues(store, id)
        #expect(c.awaiting, "the next nudge brings the mark back")
        #expect(c.offersGotIt)
        #expect(store.item(id: id)?.ignoredNudges == 1, "Got it didn't reset the count")
    }

    @Test func anUrgentNeverOffersGotItButAlwaysOffersSnooze() throws {
        let store = try store()
        let id = try #require(store.add(title: "u", priority: .urgent)).id
        for _ in 0..<6 {
            nudge(store, times: 1, every: 10)
            let c = try cues(store, id)
            #expect(!c.offersGotIt, "Urgent has no dismiss")
            #expect(c.offersSnooze)
        }
        store.gotIt(id)  // a stray call is a no-op too
        #expect(try cues(store, id).awaiting)
    }

    @Test func anUrgentPulsesOnlyAfterThreeIgnoredNudgesAndASnoozeCalmsIt() throws {
        let store = try store()
        let id = try #require(store.add(title: "u", priority: .urgent)).id
        nudge(store, times: 3, every: 10)  // nudges 1 to 3: standard
        #expect(try cues(store, id).escalated == false)
        nudge(store, times: 1, every: 10)  // the 4th: escalated
        #expect(try cues(store, id).escalated)

        try store.snooze(id, until: current.addingTimeInterval(15 * 60))
        #expect(try cues(store, id).escalated == false, "a snooze resets the escalation")
    }

    @Test func aPromotedAlertIsMarkedPromotedAndStaysSoThroughASnooze() throws {
        let store = try store()
        let id = try #require(store.add(title: "a", priority: .alert)).id
        #expect(try cues(store, id).promoted == false)
        nudge(store, times: 4, every: 30)  // the 4th nudge promotes
        var c = try cues(store, id)
        #expect(store.item(id: id)?.priority == .urgent)
        #expect(c.promoted)
        #expect(!c.offersGotIt, "now Urgent: no dismiss")
        #expect(!c.escalated, "promotion itself is standard volume")

        try store.snooze(id, until: current.addingTimeInterval(15 * 60))
        c = try cues(store, id)
        #expect(c.promoted, "a promoted Alert stays Urgent through a snooze")
    }

    @Test func changingPriorityClearsThePromotedLabel() throws {
        let store = try store()
        let id = try #require(store.add(title: "a", priority: .alert)).id
        nudge(store, times: 4, every: 30)
        #expect(try cues(store, id).promoted)
        store.setPriority(id, to: .alert)
        let c = try cues(store, id)
        #expect(!c.promoted)
        #expect(!c.awaiting, "a priority change is an answer")
    }

    @Test func aDoneItemShowsAndOffersNothing() throws {
        let store = try store()
        let id = try #require(store.add(title: "a", priority: .alert)).id
        nudge(store, times: 1, every: 30)
        store.complete(id)
        let c = try cues(store, id)
        #expect(!c.awaiting && !c.offersGotIt && !c.offersSnooze && !c.escalated)
    }

    // MARK: - The pulsing border

    @Test func aNormalItemNeverPulses() throws {
        let store = try store()
        let id = try #require(store.add(title: "n")).id
        nudge(store, times: 3, every: 30)
        #expect(try cues(store, id).pulse == .none)
    }

    @Test func aFreshAlertDoesNotPulseUntilItNudges() throws {
        let store = try store()
        let id = try #require(store.add(title: "a", priority: .alert)).id
        #expect(try cues(store, id).pulse == .none, "capture is a silent confirmation")
        nudge(store, times: 1, every: 30)
        #expect(try cues(store, id).pulse == .waitingPulse)
    }

    @Test func gotItStopsThePulseAndTheNextNudgeBringsItBack() throws {
        let store = try store()
        let id = try #require(store.add(title: "a", priority: .alert)).id
        nudge(store, times: 1, every: 30)
        #expect(try cues(store, id).pulse == .waitingPulse)
        current = current.addingTimeInterval(5)
        store.gotIt(id)
        #expect(try cues(store, id).pulse == .none)
        nudge(store, times: 1, every: 30)
        #expect(try cues(store, id).pulse == .waitingPulse)
    }

    @Test func doneStopsThePulse() throws {
        let store = try store()
        let id = try #require(store.add(title: "a", priority: .alert)).id
        nudge(store, times: 1, every: 30)
        store.complete(id)
        #expect(try cues(store, id).pulse == .none)
    }

    @Test func aSnoozeStopsThePulseAndTheWakeNudgeBringsItBack() throws {
        let store = try store()
        let id = try #require(store.add(title: "a", priority: .alert)).id
        nudge(store, times: 1, every: 30)
        try store.snooze(id, until: current.addingTimeInterval(15 * 60))
        #expect(try cues(store, id).pulse == .none)
        current = current.addingTimeInterval(15 * 60)
        store.processDueNudges()
        #expect(try cues(store, id).pulse == .waitingPulse)
    }

    @Test func aPriorityChangeStopsThePulse() throws {
        let store = try store()
        let id = try #require(store.add(title: "a", priority: .alert)).id
        nudge(store, times: 1, every: 30)
        store.setPriority(id, to: .urgent)
        #expect(try cues(store, id).pulse == .none)
        store.setPriority(id, to: .normal)
        #expect(try cues(store, id).pulse == .none)
    }

    @Test func anUnansweredUrgentPulsesAndOnlyEscalatesAfterThreeIgnoredNudges() throws {
        let store = try store()
        let id = try #require(store.add(title: "u", priority: .urgent)).id
        for _ in 0..<3 {
            nudge(store, times: 1, every: 10)
            #expect(try cues(store, id).pulse == .waitingPulse, "nudges 1 to 3 are ordinary")
        }
        nudge(store, times: 1, every: 10)
        #expect(try cues(store, id).pulse == .escalatedPulse, "the 4th is distinct")

        try store.snooze(id, until: current.addingTimeInterval(15 * 60))
        #expect(try cues(store, id).pulse == .none)
        current = current.addingTimeInterval(15 * 60)
        store.processDueNudges()
        #expect(try cues(store, id).pulse == .waitingPulse, "a snooze resets the escalation")
    }

    @Test func aPromotedAlertPulsesOrdinarilyUntilItEscalates() throws {
        let store = try store()
        let id = try #require(store.add(title: "a", priority: .alert)).id
        nudge(store, times: 4, every: 30)  // promoted on the 4th
        #expect(try cues(store, id).pulse == .waitingPulse)
        nudge(store, times: 2, every: 10)  // two Urgent repeats go unanswered
        #expect(try cues(store, id).pulse == .waitingPulse)
        nudge(store, times: 1, every: 10)  // the third goes loud, 3 repeats after promotion
        #expect(try cues(store, id).pulse == .escalatedPulse)
    }

    @Test func anItemHiddenByAnUnfinishedSnoozeNeverPulses() throws {
        // Defensive: a snooze clears the waiting state, but if an item somehow
        // carried both, it is off screen and shows nothing.
        var item = PsstItem(title: "a", priority: .alert, createdAt: current)
        item.awaitingAcknowledgement = true
        item.snoozedUntil = current.addingTimeInterval(60)
        #expect(NudgeCues(item: item, settings: settings, now: current).pulse == .none)
        #expect(NudgeCues(item: item, settings: settings, now: current.addingTimeInterval(61)).pulse == .waitingPulse)
    }
}
