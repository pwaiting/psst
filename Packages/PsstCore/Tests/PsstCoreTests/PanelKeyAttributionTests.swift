import Foundation
import Testing
@testable import PsstCore

@Suite struct PanelKeyAttributionTests {
    let start = Date(timeIntervalSince1970: 1_700_000_000)

    @Test func withNothingRecordedItIsOther() {
        #expect(PanelKeyAttribution().trigger(at: start) == .other)
    }

    @Test func aRecentClickOrEscIsTheTrigger() {
        var a = PanelKeyAttribution()
        a.note(.click, at: start)
        #expect(a.trigger(at: start) == .click)
        a.note(.escape, at: start.addingTimeInterval(1))
        #expect(a.trigger(at: start.addingTimeInterval(1.25)) == .escape, "the latest input wins")
    }

    @Test func oldInputNoLongerCounts() {
        var a = PanelKeyAttribution()
        a.note(.click, at: start)
        #expect(a.trigger(at: start.addingTimeInterval(PanelKeyAttribution.window)) == .click)
        #expect(a.trigger(at: start.addingTimeInterval(PanelKeyAttribution.window + 0.01)) == .other)
        #expect(a.trigger(at: start.addingTimeInterval(-1)) == .other, "clock set back")
    }

    @Test func aNudgeWinsOnlyWhileItIsRunning() {
        var a = PanelKeyAttribution()
        a.note(.click, at: start)
        a.nudgeBegan()
        #expect(a.trigger(at: start) == .nudge)
        a.nudgeEnded()
        #expect(a.trigger(at: start) == .click)
    }

    @Test func triggerNamesAreTheOnesLogged() {
        let all: [PanelKeyAttribution.Trigger] = [.click, .escape, .nudge, .other]
        #expect(all.map(\.rawValue) == ["click", "Esc", "nudge", "other"])
    }
}
