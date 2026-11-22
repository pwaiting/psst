import Foundation
import Testing
@testable import PsstCore

@Suite struct NudgeSchedulerTests {
    let t0 = Date(timeIntervalSince1970: 1_700_000_000)
    let settings = NudgeSettings(
        alertInterval: 30 * 60, urgentInterval: 10 * 60, escalationThreshold: 3, lateTolerance: 120)

    func minutes(_ m: Double) -> Date { t0.addingTimeInterval(m * 60) }

    func nudge(_ item: inout PsstItem, at m: Double) -> Nudge? {
        NudgeScheduler.process(&item, now: minutes(m), settings: settings)
    }

    // MARK: - Timing

    @Test func normalItemsAreNeverNudged() {
        var item = PsstItem(title: "x", priority: .normal, createdAt: t0)
        #expect(NudgeScheduler.nextDueDate(for: item, settings: settings) == nil)
        #expect(nudge(&item, at: 10_000) == nil)
    }

    @Test func captureIsNotANudgeAndTheFirstNudgeIsOneIntervalLater() {
        var alert = PsstItem(title: "a", priority: .alert, createdAt: t0)
        var urgent = PsstItem(title: "u", priority: .urgent, createdAt: t0)
        #expect(NudgeScheduler.nextDueDate(for: alert, settings: settings) == minutes(30))
        #expect(NudgeScheduler.nextDueDate(for: urgent, settings: settings) == minutes(10))

        #expect(nudge(&alert, at: 0) == nil)
        #expect(nudge(&alert, at: 29) == nil)
        #expect(nudge(&alert, at: 30) != nil)
        #expect(nudge(&urgent, at: 9) == nil)
        #expect(nudge(&urgent, at: 10) != nil)
    }

    @Test func alertRepeatsAtItsIntervalAndUrgentMoreOften() {
        var alert = PsstItem(title: "a", priority: .alert, createdAt: t0)
        _ = nudge(&alert, at: 30)
        #expect(NudgeScheduler.nextDueDate(for: alert, settings: settings) == minutes(60))
        #expect(nudge(&alert, at: 59) == nil)
        #expect(nudge(&alert, at: 60) != nil)

        var urgent = PsstItem(title: "u", priority: .urgent, createdAt: t0)
        _ = nudge(&urgent, at: 10)
        #expect(NudgeScheduler.nextDueDate(for: urgent, settings: settings) == minutes(20))
    }

    @Test func resolvedItemsAreNeverNudged() {
        var item = PsstItem(title: "x", priority: .urgent, createdAt: t0)
        item.status = .done
        #expect(NudgeScheduler.nextDueDate(for: item, settings: settings) == nil)
    }

    @Test func nextDueDateIsEarliestAcrossItems() {
        var a = PsstItem(title: "a", priority: .alert, createdAt: t0)
        var b = PsstItem(title: "b", priority: .urgent, createdAt: t0)
        _ = nudge(&a, at: 30)
        _ = nudge(&b, at: 10)
        let normal = PsstItem(title: "n", priority: .normal, createdAt: t0)
        // b is next due at +20; a at +60.
        #expect(NudgeScheduler.nextDueDate(for: [a, b, normal], settings: settings) == minutes(20))
    }

    @Test func processingManyReturnsMostUrgentFirstAndEachOnce() {
        var items = [
            PsstItem(title: "a", priority: .alert, createdAt: t0),
            PsstItem(title: "u", priority: .urgent, createdAt: t0),
        ]
        let now = minutes(30)
        let nudges = NudgeScheduler.process(&items, now: now, settings: settings)
        #expect(nudges.map(\.priority) == [.urgent, .alert])
        #expect(NudgeScheduler.process(&items, now: now, settings: settings).isEmpty)
    }

    // MARK: - Promotion (Alert becomes Urgent) and escalation (Urgent gets louder)

    @Test func alertIgnoredThreeTimesIsPromotedToUrgent() {
        var item = PsstItem(title: "x", priority: .alert, createdAt: t0)

        // Nudges at +30, +60, +90 are Alerts; the third ignored repeat is found at +120.
        for m in [30.0, 60, 90] {
            let n = nudge(&item, at: m)
            #expect(n?.priority == .alert, "at \(m)")
            #expect(n?.promoted == false)
        }
        #expect(item.ignoredNudges == 2)

        let fourth = nudge(&item, at: 120)
        #expect(fourth?.priority == .urgent)
        #expect(fourth?.promoted == true)
        #expect(fourth?.intensity == .standard)
        #expect(item.priority == .urgent)
        #expect(item.escalatedAt == minutes(120))
        // The count restarts, and the cadence is now the Urgent one.
        #expect(item.ignoredNudges == 0)
        #expect(NudgeScheduler.nextDueDate(for: item, settings: settings) == minutes(130))
    }

    @Test func answeringEveryNudgePreventsPromotion() {
        var item = PsstItem(title: "x", priority: .alert, createdAt: t0)
        for i in 1...10 {
            let n = nudge(&item, at: Double(i) * 30)
            #expect(n?.priority == .alert, "nudge \(i)")
            NudgeScheduler.answer(&item)
        }
        #expect(item.priority == .alert)
    }

    @Test func gotItOnEveryNudgeStillPromotes() {
        var item = PsstItem(title: "x", priority: .alert, createdAt: t0)
        var promotedAt: Double?
        for i in 1...4 {
            let m = Double(i) * 30
            if nudge(&item, at: m)?.promoted == true { promotedAt = m }
            // What ItemStore.gotIt does: it stores the time and nothing else.
            item.gotItAt = minutes(m)
        }
        #expect(promotedAt == 120)
        #expect(item.priority == .urgent)
    }

    @Test func urgentIsStandardForThreeNudgesThenEscalated() throws {
        var item = PsstItem(title: "x", priority: .urgent, createdAt: t0)
        var intensities: [NudgeIntensity] = []
        for i in 1...6 {
            intensities.append(try #require(nudge(&item, at: Double(i) * 10)).intensity)
        }
        #expect(intensities == [.standard, .standard, .standard, .escalated, .escalated, .escalated])
        #expect(item.priority == .urgent)
        #expect(NudgeScheduler.intensity(for: item, settings: settings) == .escalated)
    }

    @Test func promotedAlertEscalatesThreeIgnoredNudgesAfterPromotion() {
        var item = PsstItem(title: "x", priority: .alert, createdAt: t0)
        for m in [30.0, 60, 90, 120] { _ = nudge(&item, at: m) }
        #expect(item.priority == .urgent)

        // +130, +140 standard; +150 is the third ignored nudge since promotion.
        #expect(nudge(&item, at: 130)?.intensity == .standard)
        #expect(nudge(&item, at: 140)?.intensity == .standard)
        #expect(nudge(&item, at: 150)?.intensity == .escalated)
    }

    @Test func answeringReturnsEscalatedUrgentToStandardButNeverRevertsPromotion() {
        var item = PsstItem(title: "x", priority: .alert, createdAt: t0)
        for m in [30.0, 60, 90, 120, 130, 140, 150] { _ = nudge(&item, at: m) }
        #expect(NudgeScheduler.intensity(for: item, settings: settings) == .escalated)

        NudgeScheduler.answer(&item)  // what Snooze does
        #expect(NudgeScheduler.intensity(for: item, settings: settings) == .standard)
        #expect(item.priority == .urgent)
        #expect(item.ignoredNudges == 0)
        #expect(item.gotItAt == nil)
    }

    // MARK: - Got it and the awaiting mark

    @Test func gotItQuietsTheMarkUntilTheNextNudge() {
        var item = PsstItem(title: "x", priority: .alert, createdAt: t0)
        #expect(item.showsAwaitingMark == false)
        _ = nudge(&item, at: 30)
        #expect(item.showsAwaitingMark)

        item.gotItAt = minutes(31)
        #expect(item.showsAwaitingMark == false)
        #expect(item.awaitingAcknowledgement, "Got it is not an answer")

        _ = nudge(&item, at: 60)
        #expect(item.showsAwaitingMark, "a new nudge brings the mark back")
        #expect(item.ignoredNudges == 1, "the quieted nudge still counted as ignored")
    }

    @Test func gotItAtIsOptionalInStoredFiles() throws {
        let item = PsstItem(title: "x", priority: .alert, createdAt: t0)
        let encoded = try JSONEncoder().encode(item)
        var object = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        object.removeValue(forKey: "gotItAt")  // a file from before the field existed
        let old = try JSONSerialization.data(withJSONObject: object)
        let decoded = try JSONDecoder().decode(PsstItem.self, from: old)
        #expect(decoded.gotItAt == nil)

        var quieted = item
        quieted.gotItAt = minutes(5)
        let roundTrip = try JSONDecoder().decode(PsstItem.self, from: JSONEncoder().encode(quieted))
        #expect(roundTrip.gotItAt == minutes(5))
    }

    // MARK: - Snooze

    @Test func snoozedItemIsSilentUntilItEndsThenRepeatsFromThatNudge() {
        var item = PsstItem(title: "x", priority: .urgent, createdAt: t0)
        _ = nudge(&item, at: 10)
        item.snoozedUntil = minutes(70)
        NudgeScheduler.answer(&item)

        #expect(nudge(&item, at: 30) == nil)
        #expect(nudge(&item, at: 69) == nil)
        #expect(nudge(&item, at: 70) != nil, "a snooze nudges when it ends")
        #expect(item.snoozedUntil == nil)
        // A snooze is an answer, so its expiry isn't counted as an ignore.
        #expect(item.ignoredNudges == 0)
        #expect(NudgeScheduler.nextDueDate(for: item, settings: settings) == minutes(80))
    }

    // MARK: - Late nudges (sleep, quit, crash)

    @Test func aLongGapProducesOneLateNudgeThatCountsNothing() {
        var item = PsstItem(title: "x", priority: .alert, createdAt: t0)
        _ = nudge(&item, at: 30)

        // Ten hours asleep: one nudge, not twenty.
        let wake = 630.0
        let n = nudge(&item, at: wake)
        #expect(n != nil)
        #expect(n?.wasLate == true)
        #expect(item.ignoredNudges == 0, "sleep is not ignoring")
        #expect(item.priority == .alert)
        #expect(nudge(&item, at: wake) == nil)
        #expect(NudgeScheduler.nextDueDate(for: item, settings: settings) == minutes(wake + 30))
    }

    @Test func aLateNudgeNeverPromotesOrEscalates() {
        var alert = PsstItem(title: "a", priority: .alert, createdAt: t0)
        for m in [30.0, 60, 90] { _ = nudge(&alert, at: m) }
        #expect(alert.ignoredNudges == 2)
        let lateAlert = nudge(&alert, at: 90 + 500)
        #expect(lateAlert?.promoted == false)
        #expect(alert.priority == .alert)
        #expect(alert.ignoredNudges == 2)

        var urgent = PsstItem(title: "u", priority: .urgent, createdAt: t0)
        for m in [10.0, 20, 30] { _ = nudge(&urgent, at: m) }
        #expect(urgent.ignoredNudges == 2)
        let lateUrgent = nudge(&urgent, at: 30 + 600)
        #expect(lateUrgent?.intensity == .standard)
        #expect(urgent.ignoredNudges == 2)
    }

    @Test func lateToleranceBoundary() {
        var onTime = PsstItem(title: "a", priority: .urgent, createdAt: t0)
        _ = nudge(&onTime, at: 10)
        // Exactly the tolerance late (due +10, now +12) still counts: late is "more than".
        #expect(nudge(&onTime, at: 20 + 2)?.wasLate == false)
        #expect(onTime.ignoredNudges == 1)

        var late = PsstItem(title: "b", priority: .urgent, createdAt: t0)
        _ = nudge(&late, at: 10)
        let justOver = NudgeScheduler.process(
            &late, now: minutes(20).addingTimeInterval(121), settings: settings)
        #expect(justOver?.wasLate == true)
        #expect(late.ignoredNudges == 0)
    }

    @Test func manyItemsDueAfterAGapGetOneNudgeEachAndNoBurst() {
        var items = (0..<6).map { i in
            PsstItem(title: "i\(i)", priority: i.isMultiple(of: 2) ? .alert : .urgent, createdAt: t0)
        }
        let wake = minutes(600)
        let first = NudgeScheduler.process(&items, now: wake, settings: settings)
        #expect(first.count == 6)
        #expect(Set(first.map(\.itemID)).count == 6)
        #expect(first.allSatisfy { $0.wasLate })
        #expect(first.map(\.priority) == [.urgent, .urgent, .urgent, .alert, .alert, .alert])
        #expect(NudgeScheduler.process(&items, now: wake, settings: settings).isEmpty)
        #expect(NudgeScheduler.process(&items, now: wake.addingTimeInterval(60), settings: settings).isEmpty)
    }

    // MARK: - Clock changes

    @Test func aBackwardsClockJumpRestartsTheClockInsteadOfSilencingTheItem() {
        var items = [PsstItem(title: "x", priority: .alert, createdAt: t0)]
        _ = NudgeScheduler.process(&items, now: minutes(30), settings: settings)
        #expect(items[0].lastNudgedAt == minutes(30))

        // The clock is set back an hour, to -30.
        let jumped = minutes(-30)
        #expect(NudgeScheduler.repairClocks(&items, now: jumped))
        #expect(items[0].lastNudgedAt == jumped)
        #expect(NudgeScheduler.process(&items, now: jumped, settings: settings).isEmpty)
        #expect(NudgeScheduler.process(&items, now: jumped.addingTimeInterval(29 * 60), settings: settings).isEmpty)
        #expect(NudgeScheduler.process(&items, now: jumped.addingTimeInterval(30 * 60), settings: settings).count == 1)
        // And nothing repairs twice.
        #expect(!NudgeScheduler.repairClocks(&items, now: jumped.addingTimeInterval(31 * 60)))
    }

    @Test func aBackwardsJumpBeforeCaptureStartsTheClockNow() {
        var items = [PsstItem(title: "x", priority: .urgent, createdAt: t0)]
        let jumped = minutes(-120)
        #expect(NudgeScheduler.repairClocks(&items, now: jumped))
        #expect(NudgeScheduler.nextDueDate(for: items[0], settings: settings) == jumped.addingTimeInterval(600))
    }
}
