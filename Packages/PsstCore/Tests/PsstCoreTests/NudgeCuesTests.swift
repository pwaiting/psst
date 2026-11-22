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
        NudgeCues(item: try #require(store.item(id: id)), settings: store.settings)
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
        #expect(try cues(store, id) == NudgeCues(item: try #require(store.item(id: id)), settings: settings))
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
}
