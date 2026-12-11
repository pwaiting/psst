import Foundation
import Testing
@testable import PsstCore

@Suite struct PsstCommandTests {
    @Test func addWithTextAndPriority() {
        let url = URL(string: "psst://add?text=call%20the%20dentist&priority=Urgent")!
        #expect(PsstCommand.parse(url) == .add(text: "call the dentist", priority: .urgent, readDates: true))
    }

    @Test func addWithoutPriorityAndWithDatesOff() {
        #expect(PsstCommand.parse(URL(string: "psst://add?text=x&dates=no")!) == .add(text: "x", priority: nil, readDates: false))
        #expect(PsstCommand.parse(URL(string: "psst:add?title=y")!) == .add(text: "y", priority: nil, readDates: true))
    }

    @Test func badOrEmptyLinksDoNothing() {
        #expect(PsstCommand.parse(URL(string: "psst://add")!) == nil)
        #expect(PsstCommand.parse(URL(string: "psst://add?text=%20%20")!) == nil)
        #expect(PsstCommand.parse(URL(string: "psst://delete-everything")!) == nil)
        #expect(PsstCommand.parse(URL(string: "https://add?text=x")!) == nil)
        let long = String(repeating: "a", count: PsstCommand.maximumTextLength + 1)
        #expect(PsstCommand.parse(URL(string: "psst://add?text=\(long)")!) == nil)
    }

    @Test func showAndCapture() {
        #expect(PsstCommand.parse(URL(string: "psst://show")!) == .show)
        #expect(PsstCommand.parse(URL(string: "psst://")!) == .show)
        #expect(PsstCommand.parse(URL(string: "psst://capture")!) == .openCapture(text: nil))
        #expect(PsstCommand.parse(URL(string: "psst://capture?text=hi")!) == .openCapture(text: "hi"))
    }
}

@MainActor
@Suite final class OutsideCaptureTests {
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

    @Test func captureReadsDatesLikeTheBox() throws {
        let store = try makeStore()
        let item = try #require(store.capture("call Sam tomorrow at 2pm"))
        #expect(item.title == "call Sam")
        #expect(item.priority == .alert)
        #expect(item.dueAt != nil)
        let verbatim = try #require(store.capture("call Sam tomorrow", readDates: false))
        #expect(verbatim.title == "call Sam tomorrow")
        #expect(verbatim.priority == .normal)
    }

    @Test func aChosenPriorityWins() throws {
        let store = try makeStore()
        #expect(store.capture("x tomorrow", priority: .urgent)?.priority == .urgent)
        #expect(store.capture("y", priority: .alert)?.priority == .alert)
    }

    @Test func aSourceIDNeverImportsTwice() throws {
        let store = try makeStore()
        let first = try #require(store.capture("x", sourceID: "reminders:1"))
        let again = try #require(store.capture("x", sourceID: "reminders:1"))
        #expect(first.id == again.id)
        #expect(store.items.count == 1)
        #expect(store.items.first?.sourceID == "reminders:1")
    }

    @Test func nextIsTheFocusItem() throws {
        let store = try makeStore()
        store.add(title: "a")
        let urgent = try #require(store.add(title: "b", priority: .urgent))
        #expect(store.nextItem()?.id == urgent.id)
    }

    // MARK: - Reminders inbox

    @Test func remindersArePulledInAndReportedSafeOnlyWhenOnDisk() throws {
        let storage = InMemoryItemStorage()
        let store = try makeStore(storage)
        let due = current.addingTimeInterval(7200)
        let reminders = [
            IncomingReminder(id: "1", title: "call the dentist"),
            IncomingReminder(id: "2", title: "pay rent", priority: 1),
            IncomingReminder(id: "3", title: "buy milk", priority: 5, dueDate: due),
            IncomingReminder(id: "4", title: "already done", isCompleted: true),
            IncomingReminder(id: "5", title: "   "),
        ]
        let safe = ReminderInbox.importReminders(reminders, into: store)
        #expect(safe == ["1", "2", "3"])
        #expect(storage.saved?.items.map(\.title) == ["call the dentist", "pay rent", "buy milk"])
        #expect(store.items[0].priority == .normal)
        #expect(store.items[1].priority == .urgent)
        #expect(store.items[2].priority == .alert)
        #expect(store.items[2].dueAt == due)
    }

    @Test func aFailedSaveTicksNothingOffAndTheRetryAddsNoDuplicate() throws {
        let storage = InMemoryItemStorage()
        let store = try makeStore(storage)
        storage.failSaves = true
        #expect(ReminderInbox.importReminders([IncomingReminder(id: "1", title: "x")], into: store).isEmpty)
        storage.failSaves = false
        #expect(ReminderInbox.importReminders([IncomingReminder(id: "1", title: "x")], into: store) == ["1"])
        #expect(store.items.count == 1)
        #expect(storage.saved?.items.count == 1)
    }

    @Test func aReminderSeenAgainAfterAQuitIsOnlyTickedOff() throws {
        let storage = InMemoryItemStorage()
        let store = try makeStore(storage)
        _ = ReminderInbox.importReminders([IncomingReminder(id: "1", title: "x")], into: store)
        // Psst quit before ticking it off; next launch sees it again.
        let relaunched = try makeStore(storage)
        #expect(ReminderInbox.importReminders([IncomingReminder(id: "1", title: "x")], into: relaunched) == ["1"])
        #expect(relaunched.items.count == 1)
    }

    @Test func reminderPriorities() {
        #expect(ReminderInbox.priority(for: IncomingReminder(id: "", title: "", priority: 0)) == nil)
        #expect(ReminderInbox.priority(for: IncomingReminder(id: "", title: "", priority: 9)) == nil)
        #expect(ReminderInbox.priority(for: IncomingReminder(id: "", title: "", priority: 5)) == .alert)
        #expect(ReminderInbox.priority(for: IncomingReminder(id: "", title: "", priority: 1)) == .urgent)
    }
}
