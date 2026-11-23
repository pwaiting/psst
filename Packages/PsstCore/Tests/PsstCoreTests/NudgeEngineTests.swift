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
        #expect(PresencePolicy.standard.presentThreshold == 300)
        #expect(PresencePolicy.standard.awayThreshold == 1800)
    }

    @Test(arguments: [Priority.alert, Priority.urgent])
    func bothTiersShareTheSameThreeBands(priority: Priority) {
        #expect(treat(priority, idle: 0) == .deliver)
        #expect(treat(priority, idle: 299) == .deliver)
        #expect(treat(priority, idle: 300) == .deliver, "lower boundary belongs to the lower band")
        #expect(treat(priority, idle: 301) == .deliverUncounted)
        #expect(treat(priority, idle: 900) == .deliverUncounted)
        #expect(treat(priority, idle: 1800) == .deliverUncounted, "upper boundary belongs to the middle band")
        #expect(treat(priority, idle: 1801) == .hold)
        #expect(treat(priority, idle: 50_000) == .hold)
    }

    @Test(arguments: [Priority.alert, Priority.urgent])
    func lockedIsHeldAtAnyIdleTime(priority: Priority) {
        #expect(treat(priority, idle: 0, locked: true) == .hold)
        #expect(treat(priority, idle: 1000, locked: true) == .hold)
        #expect(treat(priority, idle: 5000, locked: true) == .hold)
    }

    @Test func alertAndUrgentAlwaysGetTheSameTreatment() {
        for idle in [0.0, 300, 301, 1800, 1801] {
            for locked in [false, true] {
                #expect(treat(.alert, idle: idle, locked: locked) == treat(.urgent, idle: idle, locked: locked))
            }
        }
    }

    @Test func anUnreadableSampleCountsAsPresent() {
        #expect(policy.treatment(for: .alert, sample: nil) == .deliver)
        #expect(policy.treatment(for: .urgent, sample: nil) == .deliver)
        #expect(treat(.urgent, idle: .nan) == .deliver)
        #expect(treat(.alert, idle: .infinity) == .deliver)
        #expect(treat(.alert, idle: -5) == .deliver, "a negative reading is treated as zero")
    }

    @Test func customThresholdsAreHonouredForBothTiers() {
        let quick = PresencePolicy(presentThreshold: 20, awayThreshold: 90)
        func t(_ p: Priority, _ idle: TimeInterval) -> PresenceTreatment {
            quick.treatment(for: p, sample: PresenceSample(screenLocked: false, idleSeconds: idle))
        }
        for p in [Priority.alert, .urgent] {
            #expect(t(p, 20) == .deliver)
            #expect(t(p, 21) == .deliverUncounted)
            #expect(t(p, 90) == .deliverUncounted)
            #expect(t(p, 91) == .hold)
        }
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

    // MARK: - The bands (the same for both tiers)

    @Test(arguments: [Priority.alert, Priority.urgent])
    func deliveredAndCountedUpToFiveMinutesIdle(priority: Priority) throws {
        for seconds in [0.0, 300] {
            let r = try secondNudge(priority, idle: seconds)
            #expect(r.run.nudges.count == 1, "idle \(seconds)")
            #expect(r.run.nudges.first?.uncounted == false)
            #expect(r.store.item(id: r.id)?.ignoredNudges == 1, "idle \(seconds)")
            #expect(r.run.plan.sound == (priority == .alert ? .alert : .urgent))
        }
    }

    @Test(arguments: [Priority.alert, Priority.urgent])
    func idleFiveToThirtyMinutesIsDeliveredWithSoundButNotCounted(priority: Priority) throws {
        for seconds in [301.0, 900, 1800] {
            let r = try secondNudge(priority, idle: seconds)
            #expect(r.run.nudges.count == 1, "idle \(seconds)")
            #expect(r.run.nudges.first?.uncounted == true)
            #expect(r.run.nudges.first?.wasLate == false, "uncounted for presence, not lateness")
            #expect(r.run.plan.sound == (priority == .alert ? .alert : .urgent), "with sound")
            #expect(r.run.plan.showPanel)
            #expect(r.store.item(id: r.id)?.ignoredNudges == 0, "nothing promoted or escalated by it")
            #expect(r.run.held.isEmpty)
        }
    }

    @Test(arguments: [Priority.alert, Priority.urgent])
    func heldOnlyWhenLockedOrIdleOverThirtyMinutes(priority: Priority) throws {
        for (seconds, locked) in [(1801.0, false), (10_000, false), (0, true), (1000, true)] {
            let r = try secondNudge(priority, idle: seconds, locked: locked)
            #expect(r.run.nudges.isEmpty, "idle \(seconds) locked \(locked)")
            #expect(r.run.plan == .nothing)
            #expect(r.run.held == [r.id])
            #expect(r.store.item(id: r.id)?.ignoredNudges == 0)
        }
    }

    @Test func anAlertIdleTenMinutesIsNoLongerHeld() throws {
        // Before the bands were unified an Alert was held after five minutes.
        let r = try secondNudge(.alert, idle: 600)
        #expect(r.run.nudges.count == 1)
        #expect(r.run.held.isEmpty)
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

    @Test func inOnePassBothTiersShareTheBandAndOneSound() throws {
        let (store, engine) = try make()
        let alert = try #require(store.add(title: "a", priority: .alert))
        let urgent = try #require(store.add(title: "u", priority: .urgent))
        advance(minutes: 30)
        setIdle(0)
        _ = engine.run()  // both get their first nudge
        advance(minutes: 30)

        setIdle(600)  // ten idle minutes: both delivered, neither counted
        let run = engine.run()
        #expect(Set(run.nudges.map(\.itemID)) == [alert.id, urgent.id])
        #expect(run.nudges.allSatisfy { $0.uncounted })
        #expect(run.plan.sound == .urgent, "one sound, the louder")
        #expect(run.held.isEmpty)
        #expect(store.item(id: alert.id)?.ignoredNudges == 0)
    }

    @Test func inOnePassBothTiersAreHeldTogether() throws {
        let (store, engine) = try make()
        let alert = try #require(store.add(title: "a", priority: .alert))
        let urgent = try #require(store.add(title: "u", priority: .urgent))
        advance(minutes: 30)
        setIdle(0)
        _ = engine.run()
        advance(minutes: 30)
        let before = (store.item(id: alert.id), store.item(id: urgent.id))

        setIdle(2000)
        let run = engine.run()
        #expect(run.nudges.isEmpty)
        #expect(run.held == [alert.id, urgent.id])
        #expect(store.item(id: alert.id) == before.0)
        #expect(store.item(id: urgent.id) == before.1)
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
        setIdle(1801)  // due now but the user has been away a little over thirty minutes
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
        let (store, engine) = try make(policy: PresencePolicy(presentThreshold: 20, awayThreshold: 90))
        let item = try #require(store.add(title: "x", priority: .alert))
        advance(minutes: 30)
        setIdle(95)
        #expect(engine.run().held == [item.id])
        setIdle(25)
        let uncounted = engine.run()
        #expect(uncounted.nudges.first?.uncounted == true)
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
        _ = engine.run()  // both nudge at +30 (the Urgent was due since +10, so it was late)
        advance(minutes: 30)  // now +60: the Alert is due again
        setIdle(0, locked: true)  // locked: the Alert is held
        let run = engine.run()
        #expect(run.held.contains(alert.id))

        // Whatever else is pending, the held Alert wants a look in 10 s, not a spin.
        guard case .poll(let at) = engine.nextWake() else {
            Issue.record("expected a presence poll")
            return
        }
        #expect(at <= current.addingTimeInterval(10))
        #expect(at > current)
    }

    @Test func aHeldItemPollsEvenWhenAnotherItemIsDueSooner() throws {
        let (store, engine) = try make()
        let alert = try #require(store.add(title: "a", priority: .alert))
        advance(minutes: 25)
        let urgent = try #require(store.add(title: "u", priority: .urgent))  // due at +35
        advance(minutes: 5)  // +30: the Alert is due, the Urgent isn't
        setIdle(0, locked: true)
        #expect(engine.run().held == [alert.id])
        #expect(engine.nextWake() == .poll(at: current.addingTimeInterval(10)), "10 s poll beats the Urgent's 5 min")

        advance(minutes: 4)
        advance(seconds: 55)  // the Urgent is now 5 s away
        #expect(engine.nextWake() == .poll(at: current.addingTimeInterval(5)), "its own due date wins")
        _ = urgent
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

    // MARK: - Coalescing window

    @Test func anAlertAndAnUrgentDueOneSecondApartShareOnePassAndOneSound() throws {
        // The real-world case: Alert every 30 min and Urgent every 10 min line up
        // every half hour, and the timer used to fire twice a second apart.
        let (store, engine) = try make()
        let alert = try #require(store.add(title: "a", priority: .alert))  // due at +1800
        current = Self.start.addingTimeInterval(1201)
        let urgent = try #require(store.add(title: "u", priority: .urgent))  // due at +1801
        current = Self.start.addingTimeInterval(1800)
        setIdle(0)

        let run = engine.run()
        #expect(Set(run.nudges.map(\.itemID)) == [alert.id, urgent.id])
        #expect(run.plan.sound == .urgent, "one sound, the loudest of the pass")

        advance(seconds: 1)
        #expect(engine.run() == .idle, "no second pass a second later, so no second sound")
    }

    @Test func aPassTakesWhateverIsDueWithinTenSecondsAndNothingBeyond() throws {
        let (store, engine) = try make()
        let early = try #require(store.add(title: "early", priority: .alert))  // due at +1800
        advance(seconds: 9)
        let near = try #require(store.add(title: "near", priority: .alert))  // due at +1809
        advance(seconds: 2)
        let far = try #require(store.add(title: "far", priority: .alert))  // due at +1811
        current = Self.start.addingTimeInterval(1800)  // the first is due now
        setIdle(0)

        let run = engine.run()
        #expect(Set(run.nudges.map(\.itemID)) == [early.id, near.id], "9 s ahead is in, 11 s is out")
        #expect(store.item(id: far.id)?.lastNudgedAt == nil, "the far one is untouched")
        #expect(run.plan.notifications.count == 2)
        #expect(run.plan.sound == .alert, "one sound")
        #expect(run.nudges.allSatisfy { !$0.wasLate }, "early is not late")
    }

    @Test func theWindowIsInclusiveAtExactlyTenSeconds() throws {
        let (store, engine) = try make()
        _ = try #require(store.add(title: "a", priority: .alert))
        advance(seconds: 10)
        let b = try #require(store.add(title: "b", priority: .alert))
        current = Self.start.addingTimeInterval(1800)
        setIdle(0)
        #expect(Set(engine.run().nudges.map(\.itemID)).contains(b.id))
    }

    @Test func coalescedItemsRepeatOneIntervalLaterAndAreNotNudgedTwice() throws {
        let (store, engine) = try make()
        let a = try #require(store.add(title: "a", priority: .alert))
        advance(seconds: 5)
        let b = try #require(store.add(title: "b", priority: .alert))
        current = Self.start.addingTimeInterval(1800)
        setIdle(0)
        #expect(engine.run().nudges.count == 2)

        advance(seconds: 6)  // where the second would have come due by itself
        #expect(engine.run() == .idle, "no second pass for the one already delivered")
        #expect(engine.nextWake() == .at(current.addingTimeInterval(1800 - 6)))
        #expect(store.item(id: a.id)?.lastNudgedAt == store.item(id: b.id)?.lastNudgedAt)
    }

    @Test func anItemJustBeyondTheWindowStillGetsItsOwnLaterPass() throws {
        let (store, engine) = try make()
        let alert = try #require(store.add(title: "a", priority: .alert))  // due at +1800
        current = Self.start.addingTimeInterval(1211)
        let later = try #require(store.add(title: "l", priority: .urgent))  // due at +1811
        current = Self.start.addingTimeInterval(1800)
        setIdle(0)

        let run = engine.run()
        #expect(run.nudges.map(\.itemID) == [alert.id])
        #expect(store.item(id: later.id)?.lastNudgedAt == nil, "11 s ahead is left for its own pass")
        #expect(engine.nextWake() == .at(current.addingTimeInterval(11)))
    }

    @Test func aHeldItemInsideTheWindowIsHeldLikeAnyOther() throws {
        let (store, engine) = try make()
        let a = try #require(store.add(title: "a", priority: .alert))
        advance(seconds: 6)
        let b = try #require(store.add(title: "b", priority: .alert))
        current = Self.start.addingTimeInterval(1800)
        setIdle(0, locked: true)
        let run = engine.run()
        #expect(run.nudges.isEmpty)
        #expect(run.held == [a.id, b.id])
        #expect(store.item(id: b.id)?.lastNudgedAt == nil, "untouched")
    }

    // MARK: - The window never starts a pass by itself

    @Test func aRunNineSecondsBeforeAnItemIsDueDeliversNothing() throws {
        let (store, engine) = try make()
        let item = try #require(store.add(title: "a", priority: .alert))  // due at +1800
        current = Self.start.addingTimeInterval(1800 - 9)
        setIdle(0)

        #expect(engine.run() == .idle, "9 s early is inside the window, but nothing is due")
        #expect(store.item(id: item.id)?.lastNudgedAt == nil, "untouched")
        #expect(engine.nextWake() == .at(Self.start.addingTimeInterval(1800)))

        advance(seconds: 9)
        #expect(engine.run().nudges.map(\.itemID) == [item.id], "and it nudges on time")
    }

    @Test func aHeartbeatBetweenNudgesNeverPullsAnUrgentInEarly() throws {
        // The checkpoint 2 log: Urgent nudges 11 s apart with a 20 s interval.
        let (store, engine) = try make()
        store.settings = NudgeSettings(urgentInterval: 20)
        _ = try #require(store.add(title: "u", priority: .urgent))
        advance(seconds: 20)
        setIdle(0)
        #expect(engine.run().nudges.count == 1)
        let first = current

        for offset in [3.0, 11, 12, 19] {  // a re-arm or heartbeat run at each of these
            current = first.addingTimeInterval(offset)
            #expect(engine.run() == .idle, "\(offset) s after a nudge, nothing is due")
        }
        current = first.addingTimeInterval(20)
        #expect(engine.run().nudges.count == 1, "the next nudge is a full interval after the last")
    }

    @Test func anItemDueNowAndAnotherDueFiveSecondsLaterShareOnePassAndOneSound() throws {
        let (store, engine) = try make()
        let a = try #require(store.add(title: "a", priority: .alert))
        advance(seconds: 5)
        let b = try #require(store.add(title: "b", priority: .urgent))
        current = Self.start.addingTimeInterval(1800)  // a is due now, b in 5 s
        setIdle(0)

        let run = engine.run()
        #expect(Set(run.nudges.map(\.itemID)) == [a.id, b.id])
        #expect(run.plan.sound == .urgent, "one sound, the loudest")
        advance(seconds: 5)
        #expect(engine.run() == .idle, "b's own time passes without a second pass")
    }

    @Test func ifTheOnlyItemDueNowIsHeldALaterItemIsNotPulledInEarly() throws {
        let (store, engine) = try make()
        let a = try #require(store.add(title: "a", priority: .alert))
        advance(seconds: 5)
        let b = try #require(store.add(title: "b", priority: .alert))
        current = Self.start.addingTimeInterval(1800)  // a due now, b in 5 s
        setIdle(0, locked: true)

        let run = engine.run()
        #expect(run.nudges.isEmpty)
        #expect(run.plan == .nothing)
        #expect(store.item(id: a.id)?.lastNudgedAt == nil)
        #expect(store.item(id: b.id)?.lastNudgedAt == nil, "not pulled in early")
        #expect(run.held.contains(a.id), "the hold is still recorded")

        // Coming back before b is due: a is delivered, and now b may share the pass.
        setIdle(0)
        let back = engine.run()
        #expect(Set(back.nudges.map(\.itemID)) == [a.id, b.id])
        #expect(back.nudges.allSatisfy { $0.uncounted }, "forgiven, as for any held item")
    }

    @Test func theWindowFollowsWhetherTheItemDueNowIsDeliveredNotHeld() throws {
        let (store, engine) = try make()
        let a = try #require(store.add(title: "a", priority: .alert))
        advance(seconds: 5)
        let u = try #require(store.add(title: "u", priority: .urgent))
        current = Self.start.addingTimeInterval(1800)
        setIdle(10 * 60, locked: false)  // 5 to 30 min idle: delivered, uncounted
        let run = engine.run()
        #expect(Set(run.nudges.map(\.itemID)) == [a.id, u.id], "delivered bands still coalesce")

        // And the held band, idle over 30 minutes.
        let (store2, engine2) = try make()
        _ = try #require(store2.add(title: "a", priority: .alert))
        advance(seconds: 5)
        let u2 = try #require(store2.add(title: "u", priority: .urgent))
        current = Self.start.addingTimeInterval(1800)
        setIdle(31 * 60)
        #expect(engine2.run().nudges.isEmpty)
        #expect(store2.item(id: u2.id)?.lastNudgedAt == nil)
    }
}
