import Foundation

/// One entry in the Snooze menu: a label and the time it means.
public struct SnoozeOption: Equatable, Identifiable, Sendable {
    public enum Kind: Hashable, Sendable {
        case inFifteenMinutes
        case inOneHour
        case thisEvening
        /// "Tomorrow morning", or "This morning" when it is the small hours.
        case nextMorning
    }

    public let kind: Kind
    public let label: String
    public let date: Date

    public var id: Kind { kind }
}

/// The times offered by Snooze (and, in milestone 6, by "Later"). The menu also
/// has "Pick a time…", which is UI: any future time is valid.
///
/// Snoozing always means choosing a time, so these are menu entries of equal
/// weight, never a one-click default. The hours are constants until Settings (M7).
public enum SnoozeChoices {
    /// "This evening" is 18:00.
    public static let eveningHour = 18
    /// "Tomorrow morning" is 08:00.
    public static let morningHour = 8
    /// Before this hour, "tomorrow morning" would mean the very morning ahead,
    /// so it becomes today's 08:00 and is labelled "This morning".
    public static let smallHoursEnd = 5
    /// "This evening" is left out when it is closer than this (or already past).
    public static let eveningMinimumLead: TimeInterval = 30 * 60

    /// The menu entries for `now`. The order is fixed (15 minutes, 1 hour, this
    /// evening, tomorrow morning) so each stays where the user expects it; it is
    /// not strictly chronological, since around 17:30 "This evening" comes sooner
    /// than "In 1 hour". Every date is after `now`.
    public static func options(now: Date, calendar: Calendar = .current) -> [SnoozeOption] {
        var options = [
            SnoozeOption(kind: .inFifteenMinutes, label: "In 15 minutes", date: now.addingTimeInterval(15 * 60)),
            SnoozeOption(kind: .inOneHour, label: "In 1 hour", date: now.addingTimeInterval(60 * 60)),
        ]

        if let evening = time(hour: eveningHour, on: now, calendar: calendar),
           evening.timeIntervalSince(now) >= eveningMinimumLead {
            options.append(SnoozeOption(kind: .thisEvening, label: "This evening", date: evening))
        }

        let hour = calendar.component(.hour, from: now)
        let inSmallHours = hour < smallHoursEnd
        let morningDay = inSmallHours
            ? now
            : calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))
        if let morningDay, let morning = time(hour: morningHour, on: morningDay, calendar: calendar) {
            options.append(SnoozeOption(
                kind: .nextMorning,
                label: inSmallHours ? "This morning" : "Tomorrow morning",
                date: morning
            ))
        }
        return options
    }

    /// Where "Pick a time…" opens: the first whole minute at least an hour away.
    public static func pickerStart(now: Date) -> Date {
        let anHourOn = now.addingTimeInterval(60 * 60).timeIntervalSinceReferenceDate
        return Date(timeIntervalSinceReferenceDate: (anHourOn / 60).rounded(.up) * 60)
    }

    /// The snooze time for a "Pick a time…" selection. The picker and its text
    /// show whole minutes, so seconds the user can't see are dropped. The text,
    /// the button and the stored time must all use this one value.
    public static func pickedTime(_ selection: Date) -> Date {
        let seconds = selection.timeIntervalSinceReferenceDate
        return Date(timeIntervalSinceReferenceDate: (seconds / 60).rounded(.down) * 60)
    }

    /// Whether a "Pick a time…" selection can be used: the time that would be
    /// stored is in the future. The store enforces the same rule
    /// (`SnoozeError.timeNotInFuture`); the picker uses this to disable its button.
    public static func isValidPickedTime(_ selection: Date, now: Date) -> Bool {
        pickedTime(selection) > now
    }

    private static func time(hour: Int, on day: Date, calendar: Calendar) -> Date? {
        calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day, matchingPolicy: .nextTime)
    }
}
