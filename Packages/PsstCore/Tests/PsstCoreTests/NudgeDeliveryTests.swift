import Foundation
import Testing
@testable import PsstCore

@Suite struct NudgeDeliveryTests {
    func nudge(
        _ priority: Priority,
        _ intensity: NudgeIntensity = .standard,
        promoted: Bool = false,
        late: Bool = false,
        id: UUID = UUID()
    ) -> Nudge {
        Nudge(itemID: id, priority: priority, intensity: intensity,
              promoted: promoted, wasLate: late, uncounted: late)
    }

    @Test func nothingDueMeansNothingToDo() {
        let plan = NudgeDelivery.plan(for: [])
        #expect(plan == .nothing)
        #expect(plan.sound == nil)
        #expect(plan.showPanel == false)
        #expect(plan.notifications.isEmpty)
    }

    @Test func eachTierHasItsOwnSound() {
        #expect(NudgeDelivery.plan(for: [nudge(.alert)]).sound == .alert)
        #expect(NudgeDelivery.plan(for: [nudge(.urgent)]).sound == .urgent)
        #expect(NudgeDelivery.plan(for: [nudge(.urgent, .escalated)]).sound == .urgentEscalated)
    }

    @Test func aPromotionNudgePlaysTheNormalUrgentSoundNotTheEscalatedOne() {
        let plan = NudgeDelivery.plan(for: [nudge(.urgent, .standard, promoted: true)])
        #expect(plan.sound == .urgent)
    }

    @Test func aNudgeAlwaysShowsThePanel() {
        #expect(NudgeDelivery.plan(for: [nudge(.alert)]).showPanel)
        #expect(NudgeDelivery.plan(for: [nudge(.urgent, .escalated)]).showPanel)
    }

    @Test func onePassMakesOneSoundAndTheLoudestWins() {
        let mixed = [nudge(.alert), nudge(.urgent), nudge(.alert), nudge(.urgent, .escalated)]
        #expect(NudgeDelivery.plan(for: mixed).sound == .urgentEscalated)
        #expect(NudgeDelivery.plan(for: [nudge(.alert), nudge(.urgent)]).sound == .urgent)
        #expect(NudgeDelivery.plan(for: [nudge(.alert), nudge(.alert)]).sound == .alert)
    }

    @Test func lateNudgesAreStillDeliveredWithASound() {
        // Late only means "doesn't count as ignored"; the user still needs the tap.
        #expect(NudgeDelivery.plan(for: [nudge(.urgent, late: true)]).sound == .urgent)
    }

    @Test func aBurstAfterWakingIsOneSoundAndOneSummary() {
        let burst = (0..<8).map { _ in nudge(.alert, late: true) } + [nudge(.urgent, late: true)]
        let plan = NudgeDelivery.plan(for: burst)
        #expect(plan.sound == .urgent)
        #expect(plan.notifications == [.summary(count: 9)])
        #expect(plan.highlight.count == 9, "every item is still highlighted in the panel")
    }

    @Test func threeNudgesGetThreeNotificationsAndFourGetASummary() {
        let three = (0..<3).map { _ in nudge(.alert) }
        #expect(NudgeDelivery.plan(for: three).notifications == three.map { .item($0.itemID) })

        let four = (0..<4).map { _ in nudge(.alert) }
        #expect(NudgeDelivery.plan(for: four).notifications == [.summary(count: 4)])
    }

    @Test func notificationIdentifiersAreStablePerItemSoRepeatsReplace() {
        let id = UUID()
        let first = NudgeDelivery.plan(for: [nudge(.alert, id: id)]).notifications
        let repeatNudge = NudgeDelivery.plan(for: [nudge(.urgent, .escalated, id: id)]).notifications
        #expect(first.map(\.identifier) == repeatNudge.map(\.identifier))
        #expect(first.first?.identifier == "psst.item.\(id.uuidString)")

        let other = NudgeDelivery.plan(for: [nudge(.alert)]).notifications
        #expect(other.first?.identifier != first.first?.identifier)
        #expect(NotificationDraft.summary(count: 4).identifier == NotificationDraft.summary(count: 9).identifier)
    }

    @Test func highlightKeepsTheOrderOfTheNudges() {
        let a = nudge(.urgent), b = nudge(.alert), c = nudge(.alert)
        #expect(NudgeDelivery.plan(for: [a, b, c]).highlight == [a.itemID, b.itemID, c.itemID])
    }
}
