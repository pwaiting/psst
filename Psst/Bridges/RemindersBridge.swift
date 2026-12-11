import EventKit
import Foundation
import PsstCore

/// The Apple Reminders inbox (M11): whatever lands in the Reminders list
/// "Psst" (Siri on an iPhone, Watch or in the car: "add call the dentist to my
/// Psst list") is brought into Psst and ticked off in Reminders. Off until the
/// user turns it on in Settings. The rules (mapping, no duplicates, tick off
/// only once saved) are `ReminderInbox` in PsstCore.
@MainActor
@Observable
final class RemindersBridge {
    /// For Settings: what's going on, in a sentence.
    private(set) var statusText = "Off"

    @ObservationIgnored private let store: ItemStore
    @ObservationIgnored private let eventStore = EKEventStore()
    @ObservationIgnored private var enabled = false
    @ObservationIgnored private var changeObserver: NSObjectProtocol?
    @ObservationIgnored private var poll: Timer?
    @ObservationIgnored private var syncing = false
    /// Called with how many items came in, so the panel can show them.
    @ObservationIgnored var onImported: ((Int) -> Void)?

    init(store: ItemStore) {
        self.store = store
    }

    func setEnabled(_ on: Bool) {
        guard on != enabled else { return }
        enabled = on
        PsstLog.lifecycle.notice("reminders inbox \(on ? "on" : "off", privacy: .public)")
        if on {
            start()
        } else {
            stop()
            statusText = "Off"
        }
    }

    private func start() {
        switch EKEventStore.authorizationStatus(for: .reminder) {
        case .fullAccess:
            begin()
        case .notDetermined:
            statusText = "Asking for permission…"
            eventStore.requestFullAccessToReminders { [weak self] granted, error in
                if let error {
                    PsstLog.lifecycle.notice("reminders permission request failed: \(error.localizedDescription, privacy: .public)")
                }
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard let self, self.enabled else { return }
                        if granted { self.begin() } else { self.statusText = "Psst isn't allowed to use Reminders. Turn it on in System Settings > Privacy & Security > Reminders." }
                    }
                }
            }
        default:
            statusText = "Psst isn't allowed to use Reminders. Turn it on in System Settings > Privacy & Security > Reminders."
            PsstLog.lifecycle.notice("reminders inbox: no permission")
        }
    }

    private func begin() {
        changeObserver = NotificationCenter.default.addObserver(
            forName: .EKEventStoreChanged, object: eventStore, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.sync(reason: "changed") }
        }
        // Changes from iCloud usually arrive as the notification above; the
        // poll is a safety net.
        poll = Timer.scheduledTimer(withTimeInterval: 120, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sync(reason: "poll") }
        }
        sync(reason: "start")
    }

    private func stop() {
        if let changeObserver { NotificationCenter.default.removeObserver(changeObserver) }
        changeObserver = nil
        poll?.invalidate()
        poll = nil
    }

    /// The "Psst" list, created in the default Reminders account if missing.
    private func inboxList() -> EKCalendar? {
        if let list = eventStore.calendars(for: .reminder).first(where: { $0.title == ReminderInbox.listName }) {
            return list
        }
        let list = EKCalendar(for: .reminder, eventStore: eventStore)
        list.title = ReminderInbox.listName
        guard let source = eventStore.defaultCalendarForNewReminders()?.source else {
            statusText = "Couldn't find a Reminders account to make the Psst list in."
            return nil
        }
        list.source = source
        do {
            try eventStore.saveCalendar(list, commit: true)
            PsstLog.lifecycle.notice("reminders inbox: created the Psst list")
            return list
        } catch {
            statusText = "Couldn't make the Psst list in Reminders: \(error.localizedDescription)"
            PsstLog.lifecycle.notice("reminders inbox: list creation failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    func sync(reason: String) {
        guard enabled, !syncing, let list = inboxList() else { return }
        syncing = true
        let predicate = eventStore.predicateForIncompleteReminders(
            withDueDateStarting: nil, ending: nil, calendars: [list]
        )
        eventStore.fetchReminders(matching: predicate) { [weak self] reminders in
            // Read everything here; EKReminder doesn't cross threads.
            let incoming = (reminders ?? []).map { reminder in
                IncomingReminder(
                    id: reminder.calendarItemIdentifier,
                    title: reminder.title ?? "",
                    priority: reminder.priority,
                    dueDate: Self.dueDate(of: reminder),
                    isCompleted: reminder.isCompleted
                )
            }
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.finish(incoming, reason: reason) }
            }
        }
    }

    private func finish(_ incoming: [IncomingReminder], reason: String) {
        defer { syncing = false }
        guard enabled else { return }
        let safe = ReminderInbox.importReminders(incoming, into: store)
        var ticked = 0
        for id in safe {
            guard let reminder = eventStore.calendarItem(withIdentifier: id) as? EKReminder else { continue }
            reminder.isCompleted = true
            do {
                try eventStore.save(reminder, commit: false)
                ticked += 1
            } catch {
                PsstLog.lifecycle.notice("reminders inbox: couldn't tick one off: \(error.localizedDescription, privacy: .public)")
            }
        }
        if ticked > 0 {
            do { try eventStore.commit() } catch {
                PsstLog.lifecycle.notice("reminders inbox: commit failed: \(error.localizedDescription, privacy: .public)")
            }
        }
        statusText = "On. Anything added to the Reminders list \"\(ReminderInbox.listName)\" comes into Psst."
        if !safe.isEmpty {
            PsstLog.lifecycle.notice("reminders inbox (\(reason, privacy: .public)): imported \(safe.count), ticked off \(ticked)")
            onImported?(safe.count)
        }
    }

    /// A reminder's due date. A date without a time is due at 9:00.
    nonisolated private static func dueDate(of reminder: EKReminder) -> Date? {
        guard var parts = reminder.dueDateComponents else { return nil }
        if parts.hour == nil {
            parts.hour = NaturalDate.defaultHour
            parts.minute = 0
        }
        return (parts.calendar ?? Calendar.current).date(from: parts)
    }
}
