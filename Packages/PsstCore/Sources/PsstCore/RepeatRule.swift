import Foundation

/// How an item repeats (M9). When a repeating item is Done (or Dropped, which
/// skips this time), it stays in the file as done and the next occurrence is
/// added as a new item. Only one occurrence is ever open at a time, so missed
/// days never pile up: at most one overdue copy.
public struct RepeatRule: Codable, Equatable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case daily
        /// Monday to Friday.
        case weekdays
        /// On the chosen weekdays (`weekdays`, Sunday 1 … Saturday 7).
        case weekly
        /// On `dayOfMonth` (the last day in shorter months).
        case monthly
        /// Every `interval` days, counted from the previous due date.
        case everyNDays
        /// `interval` days after it was last done ("water the plants").
        case afterDone
    }

    public var kind: Kind
    public var interval: Int
    public var weekdays: [Int]
    public var dayOfMonth: Int

    public init(_ kind: Kind, interval: Int = 1, weekdays: [Int] = [], dayOfMonth: Int = 1) {
        self.kind = kind
        self.interval = max(interval, 1)
        self.weekdays = weekdays.filter { (1...7).contains($0) }.sorted()
        self.dayOfMonth = min(max(dayOfMonth, 1), 31)
    }

    public static let daily = RepeatRule(.daily)
    public static let weekdaysOnly = RepeatRule(.weekdays)
    public static func weekly(on days: [Int]) -> RepeatRule { RepeatRule(.weekly, weekdays: days) }
    public static func monthly(on day: Int) -> RepeatRule { RepeatRule(.monthly, dayOfMonth: day) }
    public static func every(_ days: Int) -> RepeatRule { days == 1 ? .daily : RepeatRule(.everyNDays, interval: days) }
    public static func afterDone(_ days: Int) -> RepeatRule { RepeatRule(.afterDone, interval: days) }

    /// "Every day", "Every weekday", "Every Mon and Thu", "Every month on the
    /// 15th", "Every 3 days", "3 days after done".
    public var text: String {
        switch kind {
        case .daily: return "Every day"
        case .weekdays: return "Every weekday"
        case .weekly:
            let names = weekdays.map { Self.shortNames[$0 - 1] }
            if names.isEmpty { return "Every week" }
            if names.count == 1 { return "Every \(names[0])" }
            return "Every " + names.dropLast().joined(separator: ", ") + " and " + names.last!
        case .monthly: return "Every month on the \(Self.ordinal(dayOfMonth))"
        case .everyNDays: return interval == 2 ? "Every other day" : "Every \(interval) days"
        case .afterDone: return interval == 1 ? "1 day after done" : "\(interval) days after done"
        }
    }

    static let shortNames = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]

    static func ordinal(_ n: Int) -> String {
        let suffix: String
        switch (n % 100, n % 10) {
        case (11...13, _): suffix = "th"
        case (_, 1): suffix = "st"
        case (_, 2): suffix = "nd"
        case (_, 3): suffix = "rd"
        default: suffix = "th"
        }
        return "\(n)\(suffix)"
    }

    /// The next occurrence strictly after `after`, at `hour:minute`.
    ///
    /// - Parameters:
    ///   - after: usually the later of now and the previous due time, so
    ///     finishing early doesn't bring the next one back the same day.
    ///   - previousDue: the occurrence just finished, for `everyNDays`.
    ///   - doneAt: when it was done, for `afterDone`.
    public func next(
        after: Date,
        previousDue: Date?,
        doneAt: Date,
        hour: Int,
        minute: Int,
        calendar: Calendar
    ) -> Date? {
        func at(_ day: Date) -> Date? {
            calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day)
        }
        let startDay = calendar.startOfDay(for: after)

        switch kind {
        case .afterDone:
            let day = calendar.date(byAdding: .day, value: interval, to: calendar.startOfDay(for: doneAt))
            return day.flatMap(at)

        case .everyNDays:
            guard let previousDue else {
                return calendar.date(byAdding: .day, value: interval, to: startDay).flatMap(at)
            }
            var candidate = at(calendar.startOfDay(for: previousDue)) ?? previousDue
            var steps = 0
            while candidate <= after, steps < 10_000 {
                guard let moved = calendar.date(byAdding: .day, value: interval, to: candidate) else { return nil }
                candidate = moved
                steps += 1
            }
            return candidate

        case .daily, .weekdays, .weekly, .monthly:
            // Walk forward day by day (at most ~a year) to the first match.
            for offset in 0...400 {
                guard let day = calendar.date(byAdding: .day, value: offset, to: startDay),
                      matches(day, calendar: calendar),
                      let candidate = at(day), candidate > after else { continue }
                return candidate
            }
            return nil
        }
    }

    /// The first time a new repeating item is due: the next match from now
    /// (or N days from today for "every N days" / "after done").
    public func firstOccurrence(now: Date, calendar: Calendar, hour: Int = NaturalDate.defaultHour, minute: Int = 0) -> Date? {
        switch kind {
        case .everyNDays, .afterDone:
            return calendar.date(byAdding: .day, value: interval, to: calendar.startOfDay(for: now))
                .flatMap { calendar.date(bySettingHour: hour, minute: minute, second: 0, of: $0) }
        default:
            return next(after: now, previousDue: nil, doneAt: now, hour: hour, minute: minute, calendar: calendar)
        }
    }

    func matches(_ day: Date, calendar: Calendar) -> Bool {
        let weekday = calendar.component(.weekday, from: day)
        switch kind {
        case .daily: return true
        case .weekdays: return (2...6).contains(weekday)
        case .weekly: return weekdays.contains(weekday)
        case .monthly:
            let dayNumber = calendar.component(.day, from: day)
            let length = calendar.range(of: .day, in: .month, for: day)?.count ?? 31
            return dayNumber == min(dayOfMonth, length)
        case .everyNDays, .afterDone: return false
        }
    }
}
