import Foundation
import Testing
@testable import PsstCore

@Suite struct SnoozedListTests {
    let us = Locale(identifier: "en_US")

    func calendar(_ zone: String = "America/Los_Angeles") -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: zone)!
        return c
    }

    func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int = 0, in c: Calendar) -> Date {
        c.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    /// Recent macOS puts a narrow no-break space before AM/PM. The words are what
    /// matter here, so compare with an ordinary space.
    func plain(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{202F}", with: " ").replacingOccurrences(of: "\u{00A0}", with: " ")
    }

    // MARK: - Which items, in what order

    let t0 = Date(timeIntervalSince1970: 1_700_000_000)

    func item(_ title: String, snoozedFor seconds: TimeInterval?, created: TimeInterval = 0,
              status: PsstItem.Status = .active, priority: Priority = .alert) -> PsstItem {
        var item = PsstItem(title: title, priority: priority, createdAt: t0.addingTimeInterval(created))
        item.status = status
        item.snoozedUntil = seconds.map { t0.addingTimeInterval($0) }
        return item
    }

    @Test func onlyActiveItemsSnoozedIntoTheFutureAreListed() {
        let items = [
            item("future", snoozedFor: 60),
            item("never snoozed", snoozedFor: nil),
            item("ended a second ago", snoozedFor: -1),
            item("ends exactly now", snoozedFor: 0),
            item("done", snoozedFor: 600, status: .done),
            item("dropped", snoozedFor: 600, status: .dropped),
        ]
        #expect(SnoozedList.items(from: items, now: t0).map(\.title) == ["future"])
    }

    @Test func soonestWakeTimeComesFirst() {
        let items = [
            item("c", snoozedFor: 3 * 3600),
            item("a", snoozedFor: 15 * 60),
            item("b", snoozedFor: 3600),
            item("far", snoozedFor: 6 * 86400),
        ]
        #expect(SnoozedList.items(from: items, now: t0).map(\.title) == ["a", "b", "c", "far"])
    }

    @Test func priorityDoesNotChangeTheOrderAndTiesKeepCaptureOrder() {
        let items = [
            item("urgent later", snoozedFor: 7200, priority: .urgent),
            item("normal sooner", snoozedFor: 600, priority: .normal),
            item("second", snoozedFor: 3600, created: 20),
            item("first", snoozedFor: 3600, created: 10),
        ]
        #expect(SnoozedList.items(from: items, now: t0).map(\.title)
                == ["normal sooner", "first", "second", "urgent later"])
    }

    @Test func anItemDropsOutTheMomentItsTimeArrives() {
        let items = [item("a", snoozedFor: 60)]
        #expect(SnoozedList.items(from: items, now: t0.addingTimeInterval(59)).count == 1)
        #expect(SnoozedList.items(from: items, now: t0.addingTimeInterval(60)).isEmpty)
    }

    @Test func anEmptyLibraryGivesAnEmptyList() {
        #expect(SnoozedList.items(from: [], now: t0).isEmpty)
    }

    // MARK: - Wake times in plain words

    @Test func laterTodayIsToday() {
        let c = calendar()
        let now = date(2026, 11, 22, 19, 0, in: c)  // a Sunday
        let text = SnoozedList.wakeText(date(2026, 11, 22, 20, 33, in: c), now: now, calendar: c, locale: us)
        #expect(plain(text) == "Today 8:33 PM")
    }

    @Test func tomorrowIsTomorrow() {
        let c = calendar()
        let now = date(2026, 11, 22, 19, 0, in: c)
        #expect(plain(SnoozedList.wakeText(date(2026, 11, 23, 8, 0, in: c), now: now, calendar: c, locale: us))
                == "Tomorrow 8:00 AM")
        #expect(plain(SnoozedList.wakeText(date(2026, 11, 23, 0, 5, in: c), now: now, calendar: c, locale: us))
                == "Tomorrow 12:05 AM", "just after midnight is still tomorrow")
    }

    @Test func tomorrowIsByCalendarDayNotByTwentyFourHours() {
        let c = calendar()
        // Tomorrow's 07:00 is only 8 hours after 23:00, and tomorrow all the same.
        let now = date(2026, 11, 22, 23, 0, in: c)
        #expect(plain(SnoozedList.wakeText(date(2026, 11, 23, 7, 0, in: c), now: now, calendar: c, locale: us))
                == "Tomorrow 7:00 AM")
        // And 23:30 today is today even though it is nearly a day before tomorrow's 23:30.
        let morning = date(2026, 11, 22, 6, 0, in: c)
        #expect(plain(SnoozedList.wakeText(date(2026, 11, 22, 23, 30, in: c), now: morning, calendar: c, locale: us))
                == "Today 11:30 PM")
    }

    @Test func tomorrowSurvivesTheClocksChanging() {
        let c = calendar()  // US clocks go back on Sunday 1 Nov 2026
        let now = date(2026, 10, 31, 20, 0, in: c)
        #expect(plain(SnoozedList.wakeText(date(2026, 11, 1, 8, 0, in: c), now: now, calendar: c, locale: us))
                == "Tomorrow 8:00 AM")
        let spring = date(2026, 3, 7, 20, 0, in: c)  // and forward on Sunday 8 Mar
        #expect(plain(SnoozedList.wakeText(date(2026, 3, 8, 8, 0, in: c), now: spring, calendar: c, locale: us))
                == "Tomorrow 8:00 AM")
    }

    @Test func tomorrowIsStillTomorrowOnA25HourDay() {
        let c = calendar()
        // Sunday 1 Nov 2026 is 25 hours long: 24 hours after 00:30 is still Sunday.
        let now = date(2026, 11, 1, 0, 30, in: c)
        #expect(plain(SnoozedList.wakeText(date(2026, 11, 2, 8, 0, in: c), now: now, calendar: c, locale: us))
                == "Tomorrow 8:00 AM")
    }

    @Test func furtherAwayShowsTheWeekdayAndDate() {
        let c = calendar()
        let now = date(2026, 11, 22, 19, 0, in: c)
        #expect(plain(SnoozedList.wakeText(date(2026, 11, 28, 22, 28, in: c), now: now, calendar: c, locale: us))
                == "Sat, Nov 28, 10:28 PM")
        #expect(plain(SnoozedList.wakeText(date(2026, 11, 24, 9, 0, in: c), now: now, calendar: c, locale: us))
                == "Tue, Nov 24, 9:00 AM", "the day after tomorrow is a date")
    }

    @Test func aDifferentYearIsSpelledOut() {
        let c = calendar()
        let now = date(2026, 12, 30, 19, 0, in: c)
        #expect(plain(SnoozedList.wakeText(date(2027, 1, 2, 10, 0, in: c), now: now, calendar: c, locale: us))
                == "Sat, Jan 2, 2027, 10:00 AM")
    }

    @Test func theFullTextAlwaysHasTheDate() {
        let c = calendar()
        let now = date(2026, 11, 22, 19, 0, in: c)
        #expect(plain(SnoozedList.fullText(date(2026, 11, 28, 22, 28, in: c), now: now, calendar: c, locale: us))
                == "Sat, Nov 28, 10:28 PM")
        #expect(plain(SnoozedList.fullText(date(2026, 11, 22, 20, 33, in: c), now: now, calendar: c, locale: us))
                == "Sun, Nov 22, 8:33 PM", "today still shows its date: this is for checking a stray click")
        #expect(plain(SnoozedList.fullText(date(2026, 11, 23, 8, 0, in: c), now: now, calendar: c, locale: us))
                == "Mon, Nov 23, 8:00 AM")
    }

    @Test func theTimeZoneOfTheCalendarDecidesTheWords() {
        let tokyo = calendar("Asia/Tokyo")
        let instant = date(2026, 11, 28, 22, 28, in: calendar())  // Los Angeles
        let now = date(2026, 11, 22, 12, 0, in: tokyo)
        #expect(plain(SnoozedList.fullText(instant, now: now, calendar: tokyo, locale: us))
                == "Sun, Nov 29, 3:28 PM")
    }
}
