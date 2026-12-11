import Foundation
import Testing
@testable import PsstCore

@Suite struct RepeatRuleTests {
    let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    func at(_ y: Int, _ mo: Int, _ d: Int, _ h: Int = 9, _ mi: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: mo, day: d, hour: h, minute: mi)).map {
            y == 2026 ? $0 : calendar.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi))!
        }!
    }

    func next(_ rule: RepeatRule, after: Date, previous: Date? = nil, done: Date? = nil) -> Date? {
        rule.next(after: after, previousDue: previous, doneAt: done ?? after, hour: 9, minute: 0, calendar: calendar)
    }

    // Thursday 10 December 2026.
    @Test func daily() {
        #expect(next(.daily, after: at(2026, 12, 10, 8)) == at(2026, 12, 10))
        #expect(next(.daily, after: at(2026, 12, 10, 9)) == at(2026, 12, 11), "strictly after")
    }

    @Test func weekdaysSkipTheWeekend() {
        #expect(next(.weekdaysOnly, after: at(2026, 12, 11, 10)) == at(2026, 12, 14), "Friday to Monday")
    }

    @Test func weeklyOnChosenDays() {
        let monThu = RepeatRule.weekly(on: [2, 5])
        #expect(next(monThu, after: at(2026, 12, 10, 10)) == at(2026, 12, 14))
        #expect(next(monThu, after: at(2026, 12, 14, 10)) == at(2026, 12, 17))
        #expect(monThu.text == "Every Mon and Thu")
    }

    @Test func monthlyUsesTheLastDayInShortMonths() {
        let on31 = RepeatRule.monthly(on: 31)
        #expect(next(on31, after: at(2027, 1, 31, 10)) == at(2027, 2, 28))
        #expect(next(on31, after: at(2027, 2, 28, 10)) == at(2027, 3, 31))
        #expect(on31.text == "Every month on the 31st")
    }

    @Test func everyNDaysCountsFromThePreviousDueDate() {
        let every3 = RepeatRule.every(3)
        #expect(next(every3, after: at(2026, 12, 10, 10), previous: at(2026, 12, 10)) == at(2026, 12, 13))
        // Missed by a week: one occurrence, the next on the original rhythm.
        #expect(next(every3, after: at(2026, 12, 18, 10), previous: at(2026, 12, 10)) == at(2026, 12, 19))
        #expect(RepeatRule.every(2).text == "Every other day")
        #expect(RepeatRule.every(1) == .daily)
    }

    @Test func afterDoneCountsFromTheDayItWasDone() {
        let rule = RepeatRule.afterDone(4)
        #expect(next(rule, after: at(2026, 12, 20, 15), previous: at(2026, 12, 10), done: at(2026, 12, 20, 15)) == at(2026, 12, 24))
        #expect(rule.text == "4 days after done")
    }

    @Test func rulesSurviveAJSONRoundTrip() throws {
        for rule in [RepeatRule.daily, .weekdaysOnly, .weekly(on: [1, 7]), .monthly(on: 15), .every(10), .afterDone(3)] {
            let data = try JSONEncoder().encode(rule)
            #expect(try JSONDecoder().decode(RepeatRule.self, from: data) == rule)
        }
    }

    @Test func anItemWithARuleFromTheFutureStillOpens() throws {
        let item = PsstItem(title: "x", createdAt: Date())
        var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(item)) as? [String: Any])
        object["repeatRule"] = ["kind": "everyFullMoon", "interval": 1, "weekdays": [], "dayOfMonth": 1]
        let decoded = try JSONDecoder().decode(PsstItem.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(decoded.title == "x")
        #expect(decoded.repeatRule == nil)
    }
}

@MainActor
@Suite final class RepeatingItemTests {
    var current: Date
    let calendar: Calendar

    init() {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        calendar = c
        current = c.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 10, minute: 30))!
    }

    func makeStore(_ storage: ItemStorage = InMemoryItemStorage()) throws -> ItemStore {
        try ItemStore(storage: storage, calendar: calendar, now: { [unowned self] in self.current })
    }

    func at(_ d: Int, _ h: Int = 9, _ m: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: d, hour: h, minute: m))!
    }

    @Test func doneKeepsTheOccurrenceAndAddsTheNextOne() throws {
        let store = try makeStore()
        let meds = try #require(store.add(title: "meds", priority: .alert, dueAt: at(10, 9)))
        store.setRepeat(meds.id, to: .daily)

        let next = try #require(store.complete(meds.id))
        #expect(store.item(id: meds.id)?.status == .done, "never deleted")
        #expect(next.title == "meds")
        #expect(next.priority == .alert)
        #expect(next.dueAt == at(11, 9))
        #expect(next.repeatRule == .daily)
        #expect(store.items.filter(\.isActive).count == 1)
        #expect(store.visibleItems().isEmpty, "waits until tomorrow")
    }

    @Test func finishingEarlyDoesNotBringItBackTheSameDay() throws {
        current = at(10, 7)
        let store = try makeStore()
        let item = try #require(store.add(title: "x", priority: .alert, dueAt: at(10, 9)))
        store.setRepeat(item.id, to: .daily)
        #expect(store.complete(item.id)?.dueAt == at(11, 9))
    }

    @Test func missedDaysNeverPileUp() throws {
        let store = try makeStore()
        let item = try #require(store.add(title: "x", priority: .alert, dueAt: at(1, 9)))
        store.setRepeat(item.id, to: .daily)
        // Nine days late: still one open copy, and the next is tomorrow.
        #expect(store.items.filter(\.isActive).count == 1)
        #expect(store.complete(item.id)?.dueAt == at(11, 9))
        #expect(store.items.filter(\.isActive).count == 1)
    }

    @Test func dropSkipsThisTimeAndTheNextStillComes() throws {
        let store = try makeStore()
        let item = try #require(store.add(title: "x", dueAt: at(10, 9)))
        store.setRepeat(item.id, to: .weekly(on: [5]))
        let next = try #require(store.drop(item.id))
        #expect(next.dueAt == at(17, 9))
    }

    @Test func undoTakesTheNewCopyBackWithoutDeletingIt() throws {
        let store = try makeStore()
        let item = try #require(store.add(title: "x", priority: .alert, dueAt: at(10, 9)))
        store.setRepeat(item.id, to: .daily)
        let before = try #require(store.item(id: item.id))
        let next = try #require(store.complete(item.id))
        store.undoResolve(restoring: before)

        #expect(store.item(id: item.id)?.isActive == true)
        #expect(store.item(id: next.id)?.status == .dropped, "kept in the file, not deleted")
        #expect(store.items.filter(\.isActive).count == 1)
        // Done again: one new copy.
        store.complete(item.id)
        #expect(store.items.filter(\.isActive).count == 1)
    }

    @Test func aPromotedAlertComesBackAsAnAlert() throws {
        let store = try makeStore()
        let item = try #require(store.add(title: "x", priority: .alert, dueAt: at(10, 9)))
        store.setRepeat(item.id, to: .daily)
        for _ in 0..<4 {
            current = current.addingTimeInterval(1800)
            store.processDueNudges()
        }
        #expect(store.item(id: item.id)?.priority == .urgent)
        #expect(store.complete(item.id)?.priority == .alert)
    }

    @Test func stoppingTheRepeatMeansDoneIsFinal() throws {
        let store = try makeStore()
        let item = try #require(store.add(title: "x", dueAt: at(10, 9)))
        store.setRepeat(item.id, to: .daily)
        store.setRepeat(item.id, to: nil)
        #expect(store.complete(item.id) == nil)
        #expect(store.items.filter(\.isActive).isEmpty)
    }

    @Test func settingARepeatOnAnUndatedItemSchedulesIt() throws {
        let store = try makeStore()
        let item = try #require(store.add(title: "x"))
        store.setRepeat(item.id, to: RepeatRule(.weekly))
        let saved = try #require(store.item(id: item.id))
        #expect(saved.repeatRule == .weekly(on: [5]), "Thursday, from today")
        #expect(saved.dueAt == at(17, 9))
    }

    @Test func aRepeatSurvivesARelaunch() throws {
        let storage = InMemoryItemStorage()
        let store = try makeStore(storage)
        let item = try #require(store.add(title: "x", dueAt: at(10, 9)))
        store.setRepeat(item.id, to: .every(3))
        #expect(try makeStore(storage).item(id: item.id)?.repeatRule == .every(3))
    }

    // MARK: - Capture

    func parse(_ text: String) -> ParsedCapture? {
        NaturalDate.parse(text, now: current, calendar: calendar)
    }

    @Test func repeatsInCapturedText() {
        #expect(parse("take meds every day at 9pm")?.repeatRule == .daily)
        #expect(parse("take meds every day at 9pm")?.dueAt == at(10, 21))
        #expect(parse("take meds every day at 9pm")?.title == "take meds")
        #expect(parse("standup weekdays at 9:30")?.repeatRule == .weekdaysOnly)
        #expect(parse("standup weekdays at 9:30")?.dueAt == at(11, 9, 30))
        #expect(parse("gym every mon and thu at 6pm")?.repeatRule == .weekly(on: [2, 5]))
        #expect(parse("gym every mon and thu at 6pm")?.dueAt == at(10, 18))
        #expect(parse("water plants 3 days after done")?.repeatRule == .afterDone(3))
        #expect(parse("water plants 3 days after done")?.title == "water plants")
        #expect(parse("pay rent monthly on the 1st")?.repeatRule == .monthly(on: 1))
        #expect(parse("bins every other day")?.repeatRule == .every(2))
        #expect(parse("review every 2 weeks")?.repeatRule == .every(14))
        #expect(parse("journal every evening")?.dueAt == at(10, 18))
    }

    @Test func weeklyAndMonthlyTakeTheirDayFromTheStart() {
        let weekly = parse("call mum weekly from friday")
        // "from" stays in the text; the rule still gets Friday from the date.
        #expect(weekly?.repeatRule == .weekly(on: [6]))
        let monthly = parse("invoice monthly starting dec 15")
        #expect(monthly?.repeatRule == .monthly(on: 15))
        #expect(monthly?.dueAt == at(15, 9))
    }

    @Test func captureSavesTheRule() throws {
        let store = try makeStore()
        let capture = QuickCapture(store: store, draftStorage: InMemoryDraftStorage(), calendar: calendar)
        capture.setText("meds every day at 9pm")
        guard case .saved(let item) = capture.submit() else {
            Issue.record("not saved"); return
        }
        #expect(item.repeatRule == .daily)
        #expect(item.dueAt == at(10, 21))
        #expect(item.priority == .alert)
    }
}
