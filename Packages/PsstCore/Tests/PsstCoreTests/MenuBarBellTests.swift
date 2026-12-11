import Foundation
import Testing
@testable import PsstCore

@Suite struct MenuBarBellTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func nudged(_ priority: Priority, ignored: Int = 0) -> PsstItem {
        var item = PsstItem(title: "x", priority: priority, createdAt: now.addingTimeInterval(-3600))
        item.lastNudgedAt = now.addingTimeInterval(-60)
        item.awaitingAcknowledgement = true
        item.ignoredNudges = ignored
        return item
    }

    @Test func restsWithNoMarkWhenNothingIsUnanswered() {
        let quiet = PsstItem(title: "x", priority: .alert, createdAt: now)
        #expect(MenuBarBell.mark(for: [quiet], settings: NudgeSettings(), now: now) == .none)
        #expect(MenuBarBell.symbol(for: .none) == "bell")
    }

    @Test func showsADotWhileANudgeIsUnanswered() {
        #expect(MenuBarBell.mark(for: [nudged(.alert)], settings: NudgeSettings(), now: now) == .waiting)
        #expect(MenuBarBell.symbol(for: .waiting) == "bell.badge")
    }

    @Test func aSnoozedOrFinishedItemLeavesNoMark() {
        var snoozed = nudged(.alert)
        snoozed.snoozedUntil = now.addingTimeInterval(600)
        var done = nudged(.urgent)
        done.status = .done
        #expect(MenuBarBell.mark(for: [snoozed, done], settings: NudgeSettings(), now: now) == .none)
    }

    @Test func anEscalatedUrgentWins() {
        let settings = NudgeSettings()
        let urgent = nudged(.urgent, ignored: settings.escalationThreshold)
        #expect(MenuBarBell.mark(for: [nudged(.alert), urgent], settings: settings, now: now) == .escalated)
    }

    @Test func ringsBrieflyAndNotAtAllWithReduceMotion() {
        #expect(MenuBarBell.ringFrames(escalated: false, reduceMotion: false) == 6)
        #expect(MenuBarBell.ringFrames(escalated: true, reduceMotion: false) == 10)
        #expect(MenuBarBell.ringFrames(escalated: true, reduceMotion: true) == 0)
        #expect(MenuBarBell.symbol(frame: 0, of: 6, resting: .waiting) == MenuBarBell.ringingSymbol)
        #expect(MenuBarBell.symbol(frame: 1, of: 6, resting: .waiting) == "bell.badge")
        #expect(MenuBarBell.symbol(frame: 6, of: 6, resting: .none) == "bell")
    }
}
