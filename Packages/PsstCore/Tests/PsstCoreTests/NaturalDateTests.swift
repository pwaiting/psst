import Foundation
import Testing
@testable import PsstCore

@Suite struct NaturalDateTests {
    let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    /// Thursday 10 December 2026, 10:30 UTC.
    var now: Date { at(2026, 12, 10, 10, 30) }

    func at(_ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi))!
    }

    func parse(_ text: String) -> ParsedCapture? {
        NaturalDate.parse(text, now: now, calendar: calendar)
    }

    @Test func tomorrowAtTwoPM() throws {
        let p = try #require(parse("call the dentist tomorrow at 2pm"))
        #expect(p.title == "call the dentist")
        #expect(p.dueAt == at(2026, 12, 11, 14))
        #expect(p.phrase == "tomorrow at 2pm")
    }

    @Test func theOrderOfDateAndTimeDoesNotMatter() throws {
        #expect(parse("at 3:15 pm tomorrow call mom")?.dueAt == at(2026, 12, 11, 15, 15))
        #expect(parse("at 3:15 pm tomorrow call mom")?.title == "call mom")
    }

    @Test func aDateAloneIsNineInTheMorning() {
        #expect(parse("pay rent tomorrow")?.dueAt == at(2026, 12, 11, 9))
        #expect(parse("pay rent on friday")?.dueAt == at(2026, 12, 11, 9))
        #expect(parse("pay rent on friday")?.title == "pay rent")
    }

    @Test func aTimeAloneIsTodayIfAheadOtherwiseTomorrow() {
        #expect(parse("standup at 11")?.dueAt == at(2026, 12, 10, 11))
        #expect(parse("coffee at 9am")?.dueAt == at(2026, 12, 11, 9))
        #expect(parse("meds 10:00")?.dueAt == at(2026, 12, 11, 10))
        #expect(parse("meds 10:45")?.dueAt == at(2026, 12, 10, 10, 45))
    }

    @Test func anHourWithoutAmPmFromOneToSevenIsAfternoon() {
        #expect(parse("call at 2")?.dueAt == at(2026, 12, 10, 14))
        #expect(parse("call at 7")?.dueAt == at(2026, 12, 10, 19))
        #expect(parse("call at 8")?.dueAt == at(2026, 12, 11, 8))
        #expect(parse("call at 17:30")?.dueAt == at(2026, 12, 10, 17, 30))
    }

    @Test func relativeTimes() {
        #expect(parse("stretch in 20 min")?.dueAt == now.addingTimeInterval(1200))
        #expect(parse("stretch in 20 min")?.title == "stretch")
        #expect(parse("check oven in 2 hours")?.dueAt == now.addingTimeInterval(7200))
        #expect(parse("check oven in an hour")?.dueAt == now.addingTimeInterval(3600))
        #expect(parse("follow up in 3 days")?.dueAt == at(2026, 12, 13, 10, 30))
        #expect(parse("follow up in a week")?.dueAt == at(2026, 12, 17, 10, 30))
        #expect(parse("tea in half an hour")?.dueAt == now.addingTimeInterval(1800))
    }

    @Test func weekdays() {
        // Today is Thursday.
        #expect(parse("gym monday")?.dueAt == at(2026, 12, 14, 9))
        #expect(parse("gym thursday at 6pm")?.dueAt == at(2026, 12, 10, 18), "later today")
        #expect(parse("gym thursday at 8am")?.dueAt == at(2026, 12, 17, 8), "already past today: next week")
        #expect(parse("gym next thursday at 6pm")?.dueAt == at(2026, 12, 17, 18), "next is never today")
        #expect(parse("gym on sat")?.dueAt == at(2026, 12, 12, 9))
    }

    @Test func partsOfTheDay() {
        #expect(parse("email Sam tomorrow morning")?.dueAt == at(2026, 12, 11, 9))
        #expect(parse("email Sam this evening")?.dueAt == at(2026, 12, 10, 18))
        #expect(parse("email Sam this afternoon")?.dueAt == at(2026, 12, 10, 15))
        #expect(parse("take out bins tonight")?.dueAt == at(2026, 12, 10, 20))
        #expect(parse("lunch with Jo at noon")?.dueAt == at(2026, 12, 10, 12))
    }

    @Test func monthAndDay() {
        #expect(parse("wrap gifts dec 24")?.dueAt == at(2026, 12, 24, 9))
        #expect(parse("wrap gifts on December 24th at 5pm")?.dueAt == at(2026, 12, 24, 17))
        #expect(parse("renew passport 3 march")?.dueAt == at(2027, 3, 3, 9), "already past this year: next year")
        #expect(parse("renew passport on the 3rd of march")?.dueAt == at(2027, 3, 3, 9))
        #expect(parse("thing feb 31") == nil, "no such day")
    }

    @Test func plainTextIsLeftAlone() {
        for text in [
            "buy 2 tickets", "put on sun cream", "morning run", "read chapter 11",
            "fix the may release notes", "call Monica", "pay 3 bills", "in a minute I'll think",
            "the 5 pm problem",
        ] {
            let p = parse(text)
            if text == "the 5 pm problem" {
                #expect(p != nil, "an explicit time is a time")
            } else {
                #expect(p == nil, "\(text) should not parse")
            }
        }
    }

    @Test func aPhraseThatIsTheWholeTextIsNotParsed() {
        #expect(parse("tomorrow") == nil)
        #expect(parse("at 3pm") == nil)
    }

    @Test func tidyDropsDanglingConnectors() {
        #expect(NaturalDate.tidy("call mom   at") == "call mom")
        #expect(NaturalDate.tidy("pay rent ,") == "pay rent")
        #expect(NaturalDate.tidy("  dentist - ") == "dentist")
    }

    @Test func titlesKeepTheirCase() {
        #expect(parse("Call Dr. Smith Tomorrow at 2PM")?.title == "Call Dr. Smith")
    }
}
