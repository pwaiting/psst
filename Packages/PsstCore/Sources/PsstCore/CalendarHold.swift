import Foundation

/// A calendar event as the app reads it from EventKit (M12), mirrored here so
/// the "am I in a meeting?" rule can be tested.
public struct BusyEvent: Equatable, Sendable {
    public var start: Date
    public var end: Date
    public var isAllDay: Bool
    /// The event shows as Busy (or Unavailable, or the calendar can't say).
    /// "Free" and "Tentative" events never hold anything.
    public var showsAsBusy: Bool
    /// The user declined it, or it was cancelled.
    public var declinedOrCancelled: Bool

    public init(start: Date, end: Date, isAllDay: Bool = false, showsAsBusy: Bool = true, declinedOrCancelled: Bool = false) {
        self.start = start
        self.end = end
        self.isAllDay = isAllDay
        self.showsAsBusy = showsAsBusy
        self.declinedOrCancelled = declinedOrCancelled
    }

    /// Only timed, busy events the user is going to count. An all-day event
    /// (a birthday, "Working from home", a holiday) never holds a whole day of
    /// nudges.
    public var holdsNudges: Bool {
        !isAllDay && showsAsBusy && !declinedOrCancelled && end > start
    }
}

/// Calendar-aware hold (M12): while the user is in a busy event, nudges are
/// treated like quiet hours (Alerts wait and come once afterwards; Urgents
/// come silently and uncounted) and banners hide their text (the screen may be
/// shared). Back-to-back and overlapping events count as one stretch.
public struct BusyTimes: Equatable, Sendable {
    public let stretches: [DateInterval]

    public static let none = BusyTimes(events: [])

    public init(events: [BusyEvent]) {
        let sorted = events.filter(\.holdsNudges).sorted { $0.start < $1.start }
        var merged: [DateInterval] = []
        for event in sorted {
            if let last = merged.last, event.start <= last.end {
                merged[merged.count - 1] = DateInterval(start: last.start, end: max(last.end, event.end))
            } else {
                merged.append(DateInterval(start: event.start, end: event.end))
            }
        }
        stretches = merged
    }

    /// Busy at `date`: inside a stretch, its end excluded (a meeting ending at
    /// 3:00 no longer holds anything at 3:00).
    public func isBusy(at date: Date) -> Bool {
        busyUntil(at: date) != nil
    }

    /// When the stretch holding `date` ends, or nil if not busy.
    public func busyUntil(at date: Date) -> Date? {
        stretches.first { $0.start <= date && date < $0.end }?.end
    }
}
