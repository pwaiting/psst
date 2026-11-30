import Foundation
import Testing
@testable import PsstCore

@Suite struct SnoozeChoicesTests {
    func calendar(_ zone: String) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: zone)!
        return c
    }

    func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int = 0, _ s: Int = 0, in c: Calendar) -> Date {
        c.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min, second: s))!
    }

    func option(_ kind: SnoozeOption.Kind, _ options: [SnoozeOption]) -> SnoozeOption? {
        options.first { $0.kind == kind }
    }

    // MARK: - The ordinary day

    @Test func midMorningOffersEverything() {
        let c = calendar("UTC")
        let now = date(2026, 5, 10, 10, 20, in: c)
        let options = SnoozeChoices.options(now: now, calendar: c)

        #expect(options.map(\.label) == ["In 15 minutes", "In 1 hour", "This evening", "Tomorrow morning"])
        #expect(option(.inFifteenMinutes, options)?.date == date(2026, 5, 10, 10, 35, in: c))
        #expect(option(.inOneHour, options)?.date == date(2026, 5, 10, 11, 20, in: c))
        #expect(option(.thisEvening, options)?.date == date(2026, 5, 10, 18, in: c))
        #expect(option(.nextMorning, options)?.date == date(2026, 5, 11, 8, in: c))
    }

    @Test func everyEntryIsInTheFutureAndTheMenuOrderIsFixed() {
        let c = calendar("America/New_York")
        var now = date(2026, 3, 6, 0, in: c)
        let end = date(2026, 3, 11, 0, in: c)
        while now < end {  // a sweep across the spring-forward weekend
            let options = SnoozeChoices.options(now: now, calendar: c)
            #expect(options.allSatisfy { $0.date > now }, "\(now)")
            // A fixed menu order (so positions stay predictable), not a time order:
            // at 17:30 "This evening" is sooner than "In 1 hour".
            let order: [SnoozeOption.Kind] = [.inFifteenMinutes, .inOneHour, .thisEvening, .nextMorning]
            #expect(options.map(\.kind) == order.filter { k in options.contains { $0.kind == k } }, "\(now)")
            #expect(Set(options.map(\.kind)).count == options.count)
            #expect(Set(options.map(\.label)).count == options.count)
            #expect(options.contains { $0.kind == .nextMorning })
            now = now.addingTimeInterval(7 * 60)
        }
    }

    // MARK: - This evening

    @Test func eveningIsOfferedUpToThirtyMinutesBeforeAndLeftOutAfter() {
        let c = calendar("UTC")
        func hasEvening(_ h: Int, _ m: Int, _ s: Int = 0) -> Bool {
            let now = date(2026, 5, 10, h, m, s, in: c)
            return option(.thisEvening, SnoozeChoices.options(now: now, calendar: c)) != nil
        }
        #expect(hasEvening(9, 0))
        #expect(hasEvening(17, 30), "exactly 30 minutes away is still offered")
        #expect(!hasEvening(17, 30, 1), "29 minutes 59 seconds is not")
        #expect(!hasEvening(17, 45))
        #expect(!hasEvening(18, 0), "already 18:00")
        #expect(!hasEvening(21, 0))
        #expect(!hasEvening(23, 59))
    }

    @Test func eveningIsStillOfferedInTheSmallHours() {
        let c = calendar("UTC")
        let now = date(2026, 5, 10, 0, 0, in: c)  // midnight
        let options = SnoozeChoices.options(now: now, calendar: c)
        #expect(option(.thisEvening, options)?.date == date(2026, 5, 10, 18, in: c))
    }

    // MARK: - Tomorrow morning / this morning

    @Test func beforeFiveAMTheMorningIsThisMorning() {
        let c = calendar("UTC")
        for (h, m, s) in [(0, 0, 0), (2, 30, 0), (4, 59, 59)] {
            let now = date(2026, 5, 10, h, m, s, in: c)
            let morning = option(.nextMorning, SnoozeChoices.options(now: now, calendar: c))
            #expect(morning?.label == "This morning", "\(h):\(m):\(s)")
            #expect(morning?.date == date(2026, 5, 10, 8, in: c))
        }
    }

    @Test func fromFiveAMItIsTomorrowMorning() {
        let c = calendar("UTC")
        for (h, m) in [(5, 0), (7, 59), (8, 0), (12, 0), (23, 59)] {
            let now = date(2026, 5, 10, h, m, in: c)
            let morning = option(.nextMorning, SnoozeChoices.options(now: now, calendar: c))
            #expect(morning?.label == "Tomorrow morning", "\(h):\(m)")
            #expect(morning?.date == date(2026, 5, 11, 8, in: c))
        }
    }

    @Test func justBeforeMidnightOffersTomorrowMorningButNoEvening() {
        let c = calendar("UTC")
        let now = date(2026, 5, 10, 23, 59, in: c)
        let options = SnoozeChoices.options(now: now, calendar: c)
        #expect(options.map(\.kind) == [.inFifteenMinutes, .inOneHour, .nextMorning])
        #expect(option(.nextMorning, options)?.date == date(2026, 5, 11, 8, in: c))
    }

    @Test func monthAndYearEndsRollOver() {
        let c = calendar("UTC")
        let now = date(2026, 12, 31, 22, in: c)
        #expect(option(.nextMorning, SnoozeChoices.options(now: now, calendar: c))?.date
                == date(2027, 1, 1, 8, in: c))
    }

    // MARK: - Daylight saving time

    @Test func springForwardKeepsClockTimesNotElapsedHours() {
        let c = calendar("America/New_York")  // clocks go forward at 2:00 on 2026-03-08
        let evening = date(2026, 3, 7, 20, in: c)
        let morning = option(.nextMorning, SnoozeChoices.options(now: evening, calendar: c))
        #expect(morning?.date == date(2026, 3, 8, 8, in: c))
        // Only 11 real hours pass, because one hour of the night doesn't exist.
        #expect(morning?.date.timeIntervalSince(evening) == Double(11 * 3600))

        let day = date(2026, 3, 8, 10, in: c)
        #expect(option(.thisEvening, SnoozeChoices.options(now: day, calendar: c))?.date
                == date(2026, 3, 8, 18, in: c))
    }

    @Test func fallBackKeepsClockTimesToo() {
        let c = calendar("America/New_York")  // clocks go back at 2:00 on 2026-11-01
        let evening = date(2026, 10, 31, 20, in: c)
        let morning = option(.nextMorning, SnoozeChoices.options(now: evening, calendar: c))
        #expect(morning?.date == date(2026, 11, 1, 8, in: c))
        // 13 real hours: the night has an extra hour.
        #expect(morning?.date.timeIntervalSince(evening) == Double(13 * 3600))
    }

    @Test func relativeOptionsAreRealElapsedTimeAcrossADstChange() {
        let c = calendar("America/New_York")
        let now = date(2026, 3, 8, 1, 30, in: c)  // an hour before the gap closes
        let options = SnoozeChoices.options(now: now, calendar: c)
        #expect(option(.inOneHour, options)?.date == now.addingTimeInterval(3600))
        #expect(option(.inFifteenMinutes, options)?.date == now.addingTimeInterval(900))
    }

    @Test func aHalfHourDstShiftStillResolves() {
        // Lord Howe Island moves its clocks by 30 minutes (on 2026-10-04 at 02:00).
        let c = calendar("Australia/Lord_Howe")
        let now = date(2026, 10, 3, 22, in: c)
        let morning = option(.nextMorning, SnoozeChoices.options(now: now, calendar: c))
        #expect(morning?.date == date(2026, 10, 4, 8, in: c))
    }

    // MARK: - Picked times

    @Test func aPickedTimeMustBeStrictlyInTheFuture() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        #expect(SnoozeChoices.isValidPickedTime(now.addingTimeInterval(60), now: now))
        #expect(!SnoozeChoices.isValidPickedTime(now, now: now))
        #expect(!SnoozeChoices.isValidPickedTime(now.addingTimeInterval(-60), now: now))
    }

    // MARK: - Pick a time

    @Test func pickerOpensOnTheFirstWholeMinuteAtLeastAnHourAway() {
        let c = calendar("America/New_York")
        let now = date(2026, 11, 29, 18, 13, 37, in: c).addingTimeInterval(0.383)
        #expect(SnoozeChoices.pickerStart(now: now) == date(2026, 11, 29, 19, 14, in: c))
        let onTheMinute = date(2026, 11, 29, 18, 13, in: c)
        #expect(SnoozeChoices.pickerStart(now: onTheMinute) == date(2026, 11, 29, 19, 13, in: c))
    }

    @Test @MainActor func pickedTimeIsStoredExactlyAsDisplayed() throws {
        let c = calendar("America/New_York")
        let now = date(2026, 11, 29, 18, 13, 37, in: c)
        let storage = InMemoryItemStorage()
        let store = try ItemStore(storage: storage, calendar: c, now: { now })
        let id = try #require(store.add(title: "example", priority: .alert)).id
        // A selection carrying seconds the picker never shows.
        let selection = date(2026, 11, 29, 19, 14, 39, in: c).addingTimeInterval(0.383)
        let chosen = SnoozeChoices.pickedTime(selection)
        try store.snooze(id, until: chosen)

        let stored = try #require(store.item(id: id)?.snoozedUntil)
        #expect(stored == date(2026, 11, 29, 19, 14, in: c))
        let us = Locale(identifier: "en_US")
        #expect(SnoozedList.fullText(stored, now: now, calendar: c, locale: us)
            == SnoozedList.fullText(selection, now: now, calendar: c, locale: us))
        #expect(stored.timeIntervalSince(now) == 60 * 60 + 23, "about an hour, not days")
        let reloaded = try ItemStore(storage: storage, calendar: c, now: { now })
        #expect(reloaded.item(id: id)?.snoozedUntil == stored)
    }

    @Test func aSelectionWhoseShownMinuteHasStartedIsNotValid() {
        let c = calendar("UTC")
        let now = date(2026, 5, 10, 10, 20, 10, in: c)
        // Later than now, but it would be stored (and shown) as 10:20.
        #expect(!SnoozeChoices.isValidPickedTime(date(2026, 5, 10, 10, 20, 50, in: c), now: now))
        #expect(SnoozeChoices.isValidPickedTime(date(2026, 5, 10, 10, 21, in: c), now: now))
    }
}
