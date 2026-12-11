import Foundation

/// The panel's "N snoozed" list: which items are in it, in what order, and how
/// their wake times read in plain words. Pure (the clock, calendar and locale are
/// passed in), so the rules are tested here rather than inside the panel.
public enum SnoozedList {
    /// Active items hidden by a snooze that hasn't ended, soonest wake time first.
    /// Items with the same wake time keep the order they were captured in.
    /// An item whose wake time is now or past isn't snoozed any more (it is back
    /// on the panel, or about to nudge), so it is not listed.
    public static func items(from items: [PsstItem], now: Date) -> [PsstItem] {
        items
            .filter { $0.isActive && $0.isWaiting(at: now) }
            .sorted {
                let a = $0.returnsAt(now: now) ?? .distantFuture
                let b = $1.returnsAt(now: now) ?? .distantFuture
                if a != b { return a < b }
                return $0.createdAt < $1.createdAt
            }
    }

    /// When a snoozed item wakes, in plain words for the list: "Today 8:33 PM",
    /// "Tomorrow 8:00 AM", otherwise "Sat, Nov 28, 10:28 PM" (with the year when
    /// it isn't this year).
    public static func wakeText(
        _ time: Date, now: Date, calendar: Calendar = .current, locale: Locale = .current
    ) -> String {
        let clock = clockText(time, calendar: calendar, locale: locale)
        if calendar.isDate(time, inSameDayAs: now) {
            return "Today \(clock)"
        }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now),
           calendar.isDate(time, inSameDayAs: tomorrow) {
            return "Tomorrow \(clock)"
        }
        return fullText(time, now: now, calendar: calendar, locale: locale)
    }

    /// A time spelled out with its date, always: "Sat, Nov 28, 10:28 PM". The
    /// year is added when it isn't the current one ("Sat, Nov 27, 2027, 10:28 PM").
    /// The "Pick a time…" popover shows this so a stray click on the calendar is
    /// visible before the user confirms.
    public static func fullText(
        _ time: Date, now: Date, calendar: Calendar = .current, locale: Locale = .current
    ) -> String {
        let sameYear = calendar.component(.year, from: time) == calendar.component(.year, from: now)
        let dates = DateFormatter()
        dates.calendar = calendar
        dates.timeZone = calendar.timeZone
        dates.locale = locale
        dates.setLocalizedDateFormatFromTemplate(sameYear ? "EEEMMMd" : "EEEMMMdy")
        return "\(dates.string(from: time)), \(clockText(time, calendar: calendar, locale: locale))"
    }

    private static func clockText(_ time: Date, calendar: Calendar, locale: Locale) -> String {
        let clock = DateFormatter()
        clock.calendar = calendar
        clock.timeZone = calendar.timeZone
        clock.locale = locale
        clock.dateStyle = .none
        clock.timeStyle = .short
        return clock.string(from: time)
    }
}
