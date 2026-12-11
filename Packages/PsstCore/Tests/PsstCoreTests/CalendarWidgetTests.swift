import Foundation
import Testing
@testable import PsstCore

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
private func at(_ minutes: Double) -> Date { t0.addingTimeInterval(minutes * 60) }

@Suite struct BusyTimesTests {
    @Test func busyInsideATimedEventButNotAtItsEnd() {
        let busy = BusyTimes(events: [BusyEvent(start: at(0), end: at(30))])
        #expect(!busy.isBusy(at: at(-1)))
        #expect(busy.isBusy(at: at(0)))
        #expect(busy.isBusy(at: at(29)))
        #expect(!busy.isBusy(at: at(30)))
        #expect(busy.busyUntil(at: at(10)) == at(30))
    }

    @Test func allDayFreeDeclinedAndEmptyEventsHoldNothing() {
        let busy = BusyTimes(events: [
            BusyEvent(start: at(0), end: at(1440), isAllDay: true),
            BusyEvent(start: at(0), end: at(60), showsAsBusy: false),
            BusyEvent(start: at(0), end: at(60), declinedOrCancelled: true),
            BusyEvent(start: at(10), end: at(10)),
        ])
        #expect(busy.stretches.isEmpty)
        #expect(!busy.isBusy(at: at(10)))
        #expect(BusyTimes.none.busyUntil(at: t0) == nil)
    }

    @Test func backToBackAndOverlappingMeetingsAreOneStretch() {
        let busy = BusyTimes(events: [
            BusyEvent(start: at(60), end: at(90)),
            BusyEvent(start: at(0), end: at(30)),
            BusyEvent(start: at(30), end: at(45)),
            BusyEvent(start: at(40), end: at(50)),
        ])
        #expect(busy.stretches.count == 2)
        #expect(busy.busyUntil(at: at(5)) == at(50))
        #expect(!busy.isBusy(at: at(55)))
        #expect(busy.busyUntil(at: at(61)) == at(90))
    }
}

@Suite struct WidgetSnapshotTests {
    private func item(_ title: String, _ priority: Priority = .normal) -> PsstItem {
        PsstItem(title: title, priority: priority, createdAt: t0)
    }

    @Test func rowsFollowThePanelOrderAndStopAtTheLimit() {
        let visible = (1...7).map { item("item \($0)") }
        let s = WidgetSnapshot.make(visible: visible, all: visible, doneToday: 2, hideText: false, now: t0)
        #expect(s.rows.count == WidgetSnapshot.rowLimit)
        #expect(s.rows.first?.title == "item 1")
        #expect(s.total == 7)
        #expect(s.doneToday == 2)
        #expect(s.headline == "7 things")
        #expect(s.refreshAt == nil)
    }

    @Test func hiddenTextLeavesNoItemTextBehind() {
        var a = item("secret thing", .urgent)
        a.firstStep = "secret step"
        let s = WidgetSnapshot.make(visible: [a], all: [a], doneToday: 0, hideText: true, now: t0)
        #expect(s.rows == [WidgetSnapshot.Row(title: "An Urgent item", priority: .urgent)])
        #expect(s.textHidden)
        let data = try! JSONEncoder().encode(s)
        #expect(!String(decoding: data, as: UTF8.self).contains("secret"))
        #expect(s.headline == "1 thing")
    }

    @Test func refreshesWhenTheSoonestWaitingItemComesBack() {
        var snoozed = item("later")
        snoozed.snoozedUntil = at(30)
        var due = item("due")
        due.dueAt = at(10)
        var done = item("done")
        done.status = .done
        done.snoozedUntil = at(5)
        let s = WidgetSnapshot.make(visible: [], all: [snoozed, due, done], doneToday: 0, hideText: false, now: t0)
        #expect(s.refreshAt == at(10))
        #expect(s.headline == "Nothing waiting")
    }

    @Test func roundTripsThroughTheFileAndAMissingFileIsNil() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let url = dir.appendingPathComponent(WidgetSnapshot.fileName)
        #expect(WidgetSnapshot.read(from: url) == nil)
        var a = item("water plants", .alert)
        a.firstStep = "fill the can"
        let s = WidgetSnapshot.make(visible: [a], all: [a], doneToday: 1, hideText: false, now: t0)
        try s.write(to: url)
        #expect(WidgetSnapshot.read(from: url) == s)
        try FileManager.default.removeItem(at: dir)
    }
}
