import Foundation
import Testing
@testable import PsstCore

@Suite struct NudgeSchedulerTests {
    let t0 = Date(timeIntervalSince1970: 1_700_000_000)
    let settings = NudgeSettings(alertInterval: 30 * 60, urgentInterval: 10 * 60, escalationThreshold: 3)

    func minutes(_ m: Double) -> Date { t0.addingTimeInterval(m * 60) }

    @Test func normalItemsAreNeverNudged() {
        var item = PsstItem(title: "x", priority: .normal, createdAt: t0)
        #expect(NudgeScheduler.nextDueDate(for: item, settings: settings) == nil)
        #expect(NudgeScheduler.process(&item, now: minutes(10_000), settings: settings) == nil)
    }

    @Test func alertNudgesImmediatelyThenRepeatsAtInterval() {
        var item = PsstItem(title: "x", priority: .alert, createdAt: t0)
        #expect(NudgeScheduler.nextDueDate(for: item, settings: settings) == t0)

        #expect(NudgeScheduler.process(&item, now: t0, settings: settings) != nil)
        #expect(NudgeScheduler.nextDueDate(for: item, settings: settings) == minutes(30))

        #expect(NudgeScheduler.process(&item, now: minutes(29), settings: settings) == nil)
        #expect(NudgeScheduler.process(&item, now: minutes(30), settings: settings) != nil)
    }

    @Test func urgentRepeatsMoreOften() {
        var item = PsstItem(title: "x", priority: .urgent, createdAt: t0)
        _ = NudgeScheduler.process(&item, now: t0, settings: settings)
        #expect(NudgeScheduler.nextDueDate(for: item, settings: settings) == minutes(10))
    }

    @Test func alertIgnoredThreeTimesEscalatesToUrgent() {
        var item = PsstItem(title: "x", priority: .alert, createdAt: t0)

        // Nudge 1 at t0, then three more repeats that find it still unanswered.
        #expect(NudgeScheduler.process(&item, now: t0, settings: settings)?.priority == .alert)
        #expect(NudgeScheduler.process(&item, now: minutes(30), settings: settings)?.priority == .alert)
        #expect(item.ignoredNudges == 1)
        #expect(NudgeScheduler.process(&item, now: minutes(60), settings: settings)?.priority == .alert)
        #expect(item.ignoredNudges == 2)

        let fourth = NudgeScheduler.process(&item, now: minutes(90), settings: settings)
        #expect(fourth?.priority == .urgent)
        #expect(fourth?.escalated == true)
        #expect(item.priority == .urgent)
        #expect(item.escalatedAt == minutes(90))
        // Now on the urgent cadence.
        #expect(NudgeScheduler.nextDueDate(for: item, settings: settings) == minutes(100))
    }

    @Test func acknowledgingPreventsEscalation() {
        var item = PsstItem(title: "x", priority: .alert, createdAt: t0)
        for i in 0..<10 {
            let nudge = NudgeScheduler.process(&item, now: minutes(Double(i) * 30), settings: settings)
            #expect(nudge?.priority == .alert, "nudge \(i)")
            NudgeScheduler.acknowledge(&item)
        }
        #expect(item.priority == .alert)
    }

    @Test func longSleepProducesOneNudgeAndNoEscalation() {
        var item = PsstItem(title: "x", priority: .alert, createdAt: t0)
        _ = NudgeScheduler.process(&item, now: t0, settings: settings)

        // Mac asleep for ten hours: one nudge, not twenty.
        let wake = minutes(600)
        #expect(NudgeScheduler.process(&item, now: wake, settings: settings) != nil)
        #expect(NudgeScheduler.process(&item, now: wake, settings: settings) == nil)
        #expect(item.priority == .alert)
        #expect(item.ignoredNudges == 1)
    }

    @Test func snoozedItemIsSilentUntilSnoozeEnds() {
        var item = PsstItem(title: "x", priority: .urgent, createdAt: t0)
        _ = NudgeScheduler.process(&item, now: t0, settings: settings)
        item.snoozedUntil = minutes(60)
        NudgeScheduler.acknowledge(&item)

        #expect(NudgeScheduler.process(&item, now: minutes(30), settings: settings) == nil)
        #expect(NudgeScheduler.process(&item, now: minutes(60), settings: settings) != nil)
        #expect(item.snoozedUntil == nil)
        // A snooze is a response, so its expiry isn't counted as an ignore.
        #expect(item.ignoredNudges == 0)
    }

    @Test func resolvedItemsAreNeverNudged() {
        var item = PsstItem(title: "x", priority: .urgent, createdAt: t0)
        item.status = .done
        #expect(NudgeScheduler.nextDueDate(for: item, settings: settings) == nil)
    }

    @Test func nextDueDateIsEarliestAcrossItems() {
        var a = PsstItem(title: "a", priority: .alert, createdAt: t0)
        var b = PsstItem(title: "b", priority: .urgent, createdAt: t0)
        _ = NudgeScheduler.process(&a, now: t0, settings: settings)
        _ = NudgeScheduler.process(&b, now: t0, settings: settings)
        let normal = PsstItem(title: "n", priority: .normal, createdAt: t0)
        #expect(NudgeScheduler.nextDueDate(for: [a, b, normal], settings: settings) == minutes(10))
    }

    @Test func processingManyReturnsMostUrgentFirst() {
        var items = [
            PsstItem(title: "a", priority: .alert, createdAt: t0),
            PsstItem(title: "u", priority: .urgent, createdAt: t0),
        ]
        let nudges = NudgeScheduler.process(&items, now: t0, settings: settings)
        #expect(nudges.map(\.priority) == [.urgent, .alert])
    }
}
