import Foundation
import Testing
@testable import PsstCore

final class FakeIdleSource: IdleSource {
    var value: PresenceSample? = PresenceSample(screenLocked: false, idleSeconds: 0)
    private(set) var reads = 0
    func sample() -> PresenceSample? {
        reads += 1
        return value
    }
}

@Suite struct PresencePolicyTests {
    let policy = PresencePolicy.standard

    func treat(_ priority: Priority, idle: TimeInterval, locked: Bool = false) -> PresenceTreatment {
        policy.treatment(for: priority, sample: PresenceSample(screenLocked: locked, idleSeconds: idle))
    }

    @Test func theShippedThresholdsAreFiveAndThirtyMinutes() {
        #expect(PresencePolicy.standard.alertIdleThreshold == 300)
        #expect(PresencePolicy.standard.urgentIdleThreshold == 1800)
    }

    @Test func alertBands() {
        #expect(treat(.alert, idle: 0) == .deliver)
        #expect(treat(.alert, idle: 300) == .deliver, "exactly the threshold is still present")
        #expect(treat(.alert, idle: 301) == .hold)
        #expect(treat(.alert, idle: 5_000) == .hold)
        #expect(treat(.alert, idle: 0, locked: true) == .hold)
    }

    @Test func urgentBands() {
        #expect(treat(.urgent, idle: 0) == .deliver)
        #expect(treat(.urgent, idle: 300) == .deliver, "lower boundary belongs to the lower band")
        #expect(treat(.urgent, idle: 301) == .deliverUncounted)
        #expect(treat(.urgent, idle: 1800) == .deliverUncounted, "upper boundary belongs to the middle band")
        #expect(treat(.urgent, idle: 1801) == .hold)
        #expect(treat(.urgent, idle: 0, locked: true) == .hold)
        #expect(treat(.urgent, idle: 1000, locked: true) == .hold)
    }

    @Test func anUnreadableSampleCountsAsPresent() {
        #expect(policy.treatment(for: .alert, sample: nil) == .deliver)
        #expect(policy.treatment(for: .urgent, sample: nil) == .deliver)
        #expect(treat(.urgent, idle: .nan) == .deliver)
        #expect(treat(.alert, idle: .infinity) == .deliver)
        #expect(treat(.alert, idle: -5) == .deliver, "a negative reading is treated as zero")
    }

    @Test func customThresholdsAreHonoured() {
        let quick = PresencePolicy(alertIdleThreshold: 20, urgentIdleThreshold: 90)
        func t(_ p: Priority, _ idle: TimeInterval) -> PresenceTreatment {
            quick.treatment(for: p, sample: PresenceSample(screenLocked: false, idleSeconds: idle))
        }
        #expect(t(.alert, 20) == .deliver)
        #expect(t(.alert, 21) == .hold)
        #expect(t(.urgent, 21) == .deliverUncounted)
        #expect(t(.urgent, 90) == .deliverUncounted)
        #expect(t(.urgent, 91) == .hold)
    }
}

@MainActor
@Suite final class NudgeEngineTests {
    static let start = Date(timeIntervalSince1970: 1_700_000_000)
    var current = NudgeEngineTests.start
    let idle = FakeIdleSource()
    var storage = InMemoryItemStorage()

    /// A fresh world each time it is called (clock, storage, presence), so a test
    /// can build several in a loop without one leaking into the next.
    func make(policy: PresencePolicy = .standard) throws -> (ItemStore, NudgeEngine) {
        current = Self.start
        storage = InMemoryItemStorage()
        idle.value = PresenceSample(screenLocked: false, idleSeconds: 0)
        let store = try ItemStore(storage: storage, now: { [unowned self] in self.current })
        return (store, NudgeEngine(store: store, idleSource: idle, policy: policy))
    }

    func advance(minutes: Double) { current = current.addingTimeInterval(minutes * 60) }
    func advance(seconds: Double) { current = current.addingTimeInterval(seconds) }

    func setIdle(_ seconds: TimeInterval, locked: Bool = false) {
        idle.value = PresenceSample(screenLocked: locked, idleSeconds: seconds)
    }

    /// An item of `priority` that has had its first nudge (so the next one finds
    /// it unanswered and has something to count).
    func primed(_ priority: Priority) throws -> (ItemStore, NudgeEngine, PsstItem.ID) {
        let (store, engine) = try make()
        let item = try #require(store.add(title: "x", priority: priority))
        advance(minutes: priority == .alert ? 30 : 10)
        setIdle(0)
        let first = engine.run()
        #expect(first.nudges.count == 1)
        return (store, engine, item.id)
    }

    /// The next repeat of a primed item, with the user in the given state.
    func secondNudge(
        _ priority: Priority, idle seconds: TimeInterval, locked: Bool = false
    ) throws -> (store: ItemStore, id: PsstItem.ID, run: NudgeRun) {
        let (store, engine, id) = try primed(priority)
        advance(minutes: priority == .alert ? 30 : 10)
        setIdle(seconds, locked: locked)
        return (store, id, engine.run())
    }

    // MARK: - The Alert band

    @Test func alertIsDeliveredAndCountedWhilePresent() throws {
        for seconds in [0.0, 300] {
            let r = try secondNudge(.alert, idle: seconds)
            #expect(r.run.nudges.count == 1, "idle \(seconds)")
            #expect(r.run.nudges.first?.uncounted == false)
            #expect(r.store.item(id: r.id)?.ignoredNudges == 1, "idle \(seconds)")
            #expect(r.run.plan.sound == .alert)
        }
    }

    @Test func alertIsHeldWhenIdleOverFiveMinutesOrLocked() throws {
        for (seconds, locked) in [(301.0, false), (5_000, false), (0, true)] {
            let r = try secondNudge(.alert, idle: seconds, locked: locked)
            #expect(r.run.nudges.isEmpty, "idle \(seconds) locked \(locked)")
            #expect(r.run.plan == .nothing)
            #expect(r.run.held == [r.id])
            #expect(r.store.item(id: r.id)?.ignoredNudges == 0)
        }
    }

    // MARK: - The Urgent bands

    @Test func urgentIsDeliveredAndCountedUpToFiveMinutesIdle() throws {
        for seconds in [0.0, 300] {
            let r = try secondNudge(.urgent, idle: seconds)
            #expect(r.run.nudges.count == 1, "idle \(seconds)")
            #expect(r.run.nudges.first?.uncounted == false)
            #expect(r.store.item(id: r.id)?.ignoredNudges == 1, "idle \(seconds)")
            #expect(r.run.plan.sound == .urgent)
        }
    }

    @Test func urgentIdleFiveToThirtyMinutesIsDeliveredWithSoundButNotCounted() throws {
        for seconds in [301.0, 900, 1800] {
            let r = try secondNudge(.urgent, idle: seconds)
            #expect(r.run.nudges.count == 1, "idle \(seconds)")
            #expect(r.run.nudges.first?.uncounted == true)
            #expect(r.run.nudges.first?.wasLate == false, "uncounted for presence, not lateness")
            #expect(r.run.plan.sound == .urgent, "with sound")
            #expect(r.run.plan.showPanel)
            #expect(r.store.item(id: r.id)?.ignoredNudges == 0, "nothing promoted or escalated by it")
            #expect(r.run.held.isEmpty)
        }
    }

    @Test func urgentIsHeldOnlyWhenLockedOrIdleOverThirtyMinutes() throws {
        for (seconds, locked) in [(1801.0, false), (10_000, false), (0, true), (1000, true)] {
            let r = try secondNudge(.urgent, idle: seconds, locked: locked)
            #expect(r.run.nudges.isEmpty, "idle \(seconds) locked \(locked)")
            #expect(r.run.plan == .nothing)
            #expect(r.run.held == [r.id])
        }
    }

    @Test func anEscalatedUrgentDeliveredUncountedStillPlaysTheEscalatedSound() throws {
        let (store, engine) = try make()
        let item = try #require(store.add(title: "x", priority: .urgent))
        setIdle(0)
        for _ in 0..<4 {  // nudges at +10, +20, +30 and the 4th at +40, escalated
            advance(minutes: 10)
            _ = engine.run()
        }
        #expect(store.item(id: item.id)?.ignoredNudges == 3)

        advance(minutes: 10)
        setIdle(600)
        let run = engine.run()
        #expect(run.plan.sound == .urgentEscalated)
        #expect(run.nudges.first?.uncounted == true)
        #expect(store.item(id: item.id)?.ignoredNudges == 3, "stays at 3, doesn't grow")
    }

    @Test func inOnePassTheAlertIsHeldAndTheUrgentIsDeliveredWithOneSound() throws {
        let (store, engine) = try make()
        let alert = try #require(store.add(title: "a", priority: .alert))
        let urgent = try #require(store.add(title: "u", priority: .urgent))
        advance(minutes: 30)
        setIdle(0)
        _ = engine.run()  // both get their first nudge
        advance(minutes: 30)
        let alertBefore = store.item(id: alert.id)

        setIdle(600)  // ten idle minutes: past the Alert limit, inside the Urgent one
        let run = engine.run()
        #expect(run.nudges.map(\.itemID) == [urgent.id])
        #expect(run.plan.sound == .urgent)
        #expect(run.held == [alert.id])
        #expect(store.item(id: alert.id) == alertBefore, "the held Alert is untouched")
    }

    // MARK: - Holding, and coming back

    @Test func aHoldChangesNothingAndWritesNothingHoweverOftenItRuns() throws {
        let (store, engine, id) = try primed(.alert)
        advance(minutes: 30)
        setIdle(0, locked: true)
        let itemBefore = store.item(id: id)
        let savedBefore = storage.saved

        for _ in 0..<20 {
            advance(minutes: 1)
            let run = engine.run()
            #expect(run.nudges.isEmpty)
            #expect(run.plan == .nothing)
        }
        #expect(store.item(id: id) == itemBefore)
        #expect(storage.saved == savedBefore, "a hold must not write")
        #expect(engine.heldItemIDs == [id])
    }

    @Test func comingBackAfterHoursGivesOneUncountedNudgePerItemAndOneSound() throws {
        let (store, engine) = try make()
        let alert = try #require(store.add(title: "a", priority: .alert))
        let urgent = try #require(store.add(title: "u", priority: .urgent))
        advance(minutes: 30)
        setIdle(0)
        _ = engine.run()  // first nudges
        advance(minutes: 30)
        setIdle(0)
        _ = engine.run()  // second: both now have an unanswered nudge and a count
        let counts = (store.item(id: alert.id)?.ignoredNudges, store.item(id: urgent.id)?.ignoredNudges)

        setIdle(0, locked: true)
        for _ in 0..<48 {  // eight hours locked, a run every ten minutes
            advance(minutes: 10)
            #expect(engine.run().nudges.isEmpty)
        }
        #expect(engine.heldItemIDs == [alert.id, urgent.id])

        setIdle(1)  // back
        let run = engine.run()
        #expect(Set(run.nudges.map(\.itemID)) == [alert.id, urgent.id])
        #expect(run.nudges.allSatisfy { $0.uncounted && $0.wasLate })
        #expect(run.plan.sound == .urgent, "one sound")
        #expect(run.plan.notifications.count == 2)
        #expect(store.item(id: alert.id)?.ignoredNudges == counts.0)
        #expect(store.item(id: urgent.id)?.ignoredNudges == counts.1)
        #expect(engine.heldItemIDs.isEmpty)
        advance(minutes: 1)
        #expect(engine.run().nudges.isEmpty, "and not again")
    }

    @Test func aHoldShorterThanTheLateToleranceIsStillForgiven() throws {
        let (store, engine, id) = try primed(.alert)  // first nudge at +30
        advance(minutes: 30)
        setIdle(301)  // due now but the user has been away a little over five minutes
        #expect(engine.run().nudges.isEmpty)

        advance(seconds: 90)  // back after 90 s: inside the 120 s tolerance
        setIdle(0)
        let run = engine.run()
        #expect(run.nudges.first?.wasLate == false, "not late by the clock")
        #expect(run.nudges.first?.uncounted == true, "but forgiven because it was held")
        #expect(store.item(id: id)?.ignoredNudges == 0, "would have been 1 without the hold")
    }

    @Test func aNudgeIsNotForgivenJustBecauseItIsLate() throws {
        // The reverse: ordinary lateness (nothing was held) is handled by the
        // scheduler's tolerance, which the engine leaves alone.
        let (store, engine, id) = try primed(.alert)
        advance(minutes: 30)
        advance(seconds: 100)  // 100 s late, inside the tolerance, nobody held it
        setIdle(0)
        let run = engine.run()
        #expect(run.nudges.first?.uncounted == false)
        #expect(store.item(id: id)?.ignoredNudges == 1)
    }

    @Test func absenceNeverPromotesAnAlert() throws {
        let (store, engine) = try make()
        let alert = try #require(store.add(title: "a", priority: .alert))
        setIdle(0)
        for _ in 0..<3 {  // nudges at +30, +60, +90: two ignored
            advance(minutes: 30)
            _ = engine.run()
        }
        #expect(store.item(id: alert.id)?.ignoredNudges == 2)

        setIdle(0, locked: true)
        for _ in 0..<60 {  // ten hours away
            advance(minutes: 10)
            _ = engine.run()
        }
        setIdle(0)
        let back = engine.run()
        #expect(back.nudges.count == 1)
        #expect(back.nudges.first?.promoted == false)
        #expect(store.item(id: alert.id)?.priority == .alert)
        #expect(store.item(id: alert.id)?.ignoredNudges == 2, "still 2: the absence counted for nothing")
    }

    @Test func absenceNeverEscalatesAnUrgent() throws {
        let (store, engine) = try make()
        let urgent = try #require(store.add(title: "u", priority: .urgent))
        setIdle(0)
        for _ in 0..<3 {  // nudges at +10, +20, +30: two ignored
            advance(minutes: 10)
            _ = engine.run()
        }
        #expect(store.item(id: urgent.id)?.ignoredNudges == 2)

        setIdle(0, locked: true)
        for _ in 0..<60 {
            advance(minutes: 10)
            _ = engine.run()
        }
        setIdle(0)
        let back = engine.run()
        #expect(back.nudges.first?.intensity == .standard)
        #expect(store.item(id: urgent.id)?.ignoredNudges == 2)
        #expect(back.plan.sound == .urgent, "not the escalated sound")
    }

    @Test func aHoldForAnItemThenFinishedIsDroppedAndNeverForgivesLater() throws {
        let (store, engine, id) = try primed(.alert)
        advance(minutes: 30)
        setIdle(0, locked: true)
        _ = engine.run()
        #expect(engine.heldItemIDs == [id])

        store.complete(id)
        setIdle(0)
        #expect(engine.run().nudges.isEmpty)
        #expect(engine.heldItemIDs.isEmpty, "the stale hold is gone")

        advance(minutes: 5)
        store.reopen(id)  // Undo: a fresh clock
        advance(minutes: 30)
        let later = engine.run()
        #expect(later.nudges.count == 1)
        #expect(later.nudges.first?.uncounted == false)
    }

    @Test func nothingDueRecordsNoHoldAndDoesNotEvenLookAtPresence() throws {
        let (store, engine) = try make()
        _ = store.add(title: "a", priority: .alert)
        setIdle(0, locked: true)
        let run = engine.run()  // nothing is due yet
        #expect(run == .idle)
        #expect(engine.heldItemIDs.isEmpty)
        #expect(idle.reads == 0)
    }

    @Test func anUnreadablePresenceSourceCountsAsPresent() throws {
        let (store, engine, id) = try primed(.alert)
        advance(minutes: 30)
        idle.value = nil
        let run = engine.run()
        #expect(run.nudges.count == 1)
        #expect(run.sample == nil)
        #expect(store.item(id: id)?.ignoredNudges == 1)
    }

    @Test func customThresholdsReachTheEngine() throws {
        let (store, engine) = try make(policy: PresencePolicy(alertIdleThreshold: 20, urgentIdleThreshold: 90))
        let item = try #require(store.add(title: "x", priority: .alert))
        advance(minutes: 30)
        setIdle(25)
        #expect(engine.run().held == [item.id])
        setIdle(10)
        #expect(engine.run().nudges.count == 1)
    }

    // MARK: - Waking

    @Test func nextWakeIsTheNextDueDateOrNothing() throws {
        let (store, engine) = try make()
        #expect(engine.nextWake() == .none)
        _ = store.add(title: "n")
        #expect(engine.nextWake() == .none, "Normal items never nudge")
        _ = store.add(title: "a", priority: .alert)
        #expect(engine.nextWake() == .at(current.addingTimeInterval(30 * 60)))
        _ = store.add(title: "u", priority: .urgent)
        #expect(engine.nextWake() == .at(current.addingTimeInterval(10 * 60)))
    }

    @Test func whileSomethingIsHeldTheEnginePollsEveryTenSeconds() throws {
        let (_, engine, _) = try primed(.alert)
        advance(minutes: 30)
        setIdle(0, locked: true)
        _ = engine.run()
        #expect(engine.nextWake() == .poll(at: current.addingTimeInterval(10)))
        advance(seconds: 4)
        #expect(engine.nextWake() == .poll(at: current.addingTimeInterval(10)), "relative to now")
    }

    @Test func aHeldItemDoesNotSpinTheTimerAndAnEarlierItemStillWakesUsOnTime() throws {
        let (store, engine) = try make()
        let alert = try #require(store.add(title: "a", priority: .alert))
        _ = try #require(store.add(title: "u", priority: .urgent))
        advance(minutes: 30)
        setIdle(0)
        _ = engine.run()  // first nudges at +30; Urgent next due +40, Alert +60
        advance(minutes: 30)  // now +60: the Alert is due
        setIdle(600)  // Alert held, Urgent delivered (due since +40, lastNudged now +60)
        let run = engine.run()
        #expect(run.held == [alert.id])

        // The Urgent is next due in 10 minutes, but the held Alert wants a look in 10 s.
        #expect(engine.nextWake() == .poll(at: current.addingTimeInterval(10)))

        // Close to the Urgent's due time, its own due date wins over the poll.
        advance(minutes: 9)
        advance(seconds: 55)
        #expect(engine.nextWake() == .poll(at: current.addingTimeInterval(5)))
    }

    @Test func anUrgentDeliveredUncountedNeedsNoPolling() throws {
        let (_, engine, _) = try primed(.urgent)
        advance(minutes: 10)
        setIdle(600)
        let run = engine.run()
        #expect(run.nudges.count == 1)
        #expect(engine.nextWake() == .at(current.addingTimeInterval(10 * 60)))
    }

    @Test func aBackwardsClockChangeIsRepairedByARunEvenWhenNothingIsDue() throws {
        let (store, engine, id) = try primed(.alert)
        advance(minutes: -60)  // the clock is set back an hour
        let run = engine.run()
        #expect(run == .idle)
        #expect(store.item(id: id)?.lastNudgedAt == current, "repaired")
        #expect(storage.saved?.items.first?.lastNudgedAt == current, "and saved")
        #expect(engine.nextWake() == .at(current.addingTimeInterval(30 * 60)))
    }
}
