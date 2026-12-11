import EventKit
import Foundation
import PsstCore

/// Calendar-aware hold (M12): knows whether the user is in a busy calendar
/// event right now. Off until turned on in Settings. Reads events only; never
/// writes to the calendar. The rule (which events count, back-to-back meetings)
/// is `BusyTimes` in PsstCore. Event titles are never read or logged.
@MainActor
@Observable
final class CalendarHoldSource {
    private(set) var statusText = "Off"

    @ObservationIgnored private let eventStore = EKEventStore()
    @ObservationIgnored private var enabled = false
    @ObservationIgnored private var busy = BusyTimes.none
    @ObservationIgnored private var loadedAt: Date?
    @ObservationIgnored private var changeObserver: NSObjectProtocol?
    @ObservationIgnored private var refreshTimer: Timer?
    @ObservationIgnored private var lastBusy = false

    /// Read this many hours ahead; refreshed well before it runs out.
    private static let lookahead: TimeInterval = 12 * 3600
    private static let refreshEvery: TimeInterval = 15 * 60

    func setEnabled(_ on: Bool) {
        guard on != enabled else { return }
        enabled = on
        PsstLog.alert.notice("calendar hold \(on ? "on" : "off", privacy: .public)")
        if on {
            start()
        } else {
            stop()
            busy = .none
            statusText = "Off"
        }
    }

    /// Busy at `date` (the real time, not the DEBUG item clock).
    func isBusy(at date: Date = Date()) -> Bool {
        guard enabled else { return false }
        if let loadedAt, date.timeIntervalSince(loadedAt) > Self.refreshEvery * 2 { reload() }
        let now = busy.isBusy(at: date)
        if now != lastBusy {
            lastBusy = now
            PsstLog.alert.notice("calendar hold: \(now ? "busy, nudges held" : "free again", privacy: .public)")
        }
        return now
    }

    private func start() {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess:
            begin()
        case .notDetermined:
            statusText = "Asking for permission…"
            eventStore.requestFullAccessToEvents { [weak self] granted, error in
                if let error {
                    PsstLog.alert.notice("calendar permission request failed: \(error.localizedDescription, privacy: .public)")
                }
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard let self, self.enabled else { return }
                        if granted { self.begin() } else { self.statusText = Self.noPermission }
                    }
                }
            }
        default:
            statusText = Self.noPermission
            PsstLog.alert.notice("calendar hold: no permission")
        }
    }

    private static let noPermission = "Psst isn't allowed to read your calendars. Turn it on in System Settings > Privacy & Security > Calendars."

    private func begin() {
        changeObserver = NotificationCenter.default.addObserver(
            forName: .EKEventStoreChanged, object: eventStore, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
        refreshTimer = Timer.scheduledTimer(withTimeInterval: Self.refreshEvery, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
        reload()
    }

    private func stop() {
        if let changeObserver { NotificationCenter.default.removeObserver(changeObserver) }
        changeObserver = nil
        refreshTimer?.invalidate()
        refreshTimer = nil
        loadedAt = nil
    }

    private func reload() {
        guard enabled, EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return }
        let now = Date()
        // Start a little back so a meeting already under way is included.
        let predicate = eventStore.predicateForEvents(
            withStart: now.addingTimeInterval(-6 * 3600),
            end: now.addingTimeInterval(Self.lookahead),
            calendars: nil
        )
        let events = eventStore.events(matching: predicate).map { event in
            BusyEvent(
                start: event.startDate,
                end: event.endDate,
                isAllDay: event.isAllDay,
                showsAsBusy: event.availability != .free && event.availability != .tentative,
                declinedOrCancelled: event.status == .canceled || Self.declined(event)
            )
        }
        busy = BusyTimes(events: events)
        loadedAt = now
        if let until = busy.busyUntil(at: now) {
            statusText = "On. In a busy event until \(until.formatted(date: .omitted, time: .shortened)): Alerts wait, Urgents come silently."
        } else {
            statusText = "On. During busy calendar events, Alerts wait and Urgents come silently."
        }
    }

    /// The user's own answer to an invitation was No.
    private static func declined(_ event: EKEvent) -> Bool {
        event.attendees?.first(where: \.isCurrentUser)?.participantStatus == .declined
    }
}
