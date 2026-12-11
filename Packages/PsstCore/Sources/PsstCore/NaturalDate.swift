import Foundation

/// What quick capture understood from the typed text.
public struct ParsedCapture: Equatable, Sendable {
    /// The text with the date phrase taken out ("call the dentist").
    public var title: String
    /// When the item is due.
    public var dueAt: Date
    /// The words that were read as a date ("tomorrow at 2pm"), for the preview.
    public var phrase: String
    /// "every monday", "daily", "every 3 days", "2 days after done" (M9).
    public var repeatRule: RepeatRule?

    public init(title: String, dueAt: Date, phrase: String, repeatRule: RepeatRule? = nil) {
        self.title = title
        self.dueAt = dueAt
        self.phrase = phrase
        self.repeatRule = repeatRule
    }
}

/// Reads dates and times out of captured text: "call the dentist tomorrow at
/// 2pm", "pay rent friday", "stretch in 20 min", "dec 24 noon". Pure and
/// deterministic: `now` and `calendar` are passed in.
///
/// Deliberately cautious, because a wrong guess is worse than none: a bare
/// number is never a time ("buy 2 tickets"), short weekday names need "on" or
/// "next" and must end the phrase ("put on sun cream" stays as typed), and parts of the day need "this", "in the",
/// "today" or "tomorrow" ("morning run" stays as typed). If removing the phrase
/// would leave no text, nothing is parsed.
///
/// Rules: a date with no time is due at 9:00. A time with no date is today if
/// still ahead, otherwise tomorrow. A weekday is the next one (today if the time
/// is still ahead; "next" never means today). An hour with no am/pm from 1 to 7
/// is afternoon. A month and day already past this year means next year.
public enum NaturalDate {
    public static let defaultHour = 9

    public static func parse(_ text: String, now: Date, calendar: Calendar = .current) -> ParsedCapture? {
        let ns = text as NSString
        var removed: [NSRange] = []
        var day: Date?            // start of the chosen day
        var weekday: (number: Int, next: Bool)?
        var time: (hour: Int, minute: Int)?
        var relative: Date?
        var rule: RepeatRule?

        func take(_ pattern: String, _ handle: ([String?]) -> Bool) {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return }
            for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
                guard !removed.contains(where: { NSIntersectionRange($0, match.range).length > 0 }) else { continue }
                var groups: [String?] = []
                for index in 0..<match.numberOfRanges {
                    let r = match.range(at: index)
                    groups.append(r.location == NSNotFound ? nil : ns.substring(with: r).lowercased())
                }
                if handle(groups) {
                    removed.append(match.range)
                    return
                }
            }
        }

        // 0. Repeats (M9). These come first so "every monday" isn't read as
        // just "monday".
        let dayNames = #"(?:monday|tuesday|wednesday|thursday|friday|saturday|sunday|mon|tues|tue|wed|thurs|thur|thu|fri|sat|sun)"#
        take(#"\bevery\s+("# + dayNames + #"(?:\s*(?:,|and|&)\s*"# + dayNames + #")*)\b"#) { g in
            guard rule == nil, let list = g[1] else { return false }
            let found = list
                .components(separatedBy: CharacterSet(charactersIn: ", &"))
                .filter { !$0.isEmpty && $0 != "and" }
                .compactMap(weekdayNumber)
            guard !found.isEmpty else { return false }
            rule = .weekly(on: Array(Set(found)))
            return true
        }
        take(#"\bevery\s+(morning|afternoon|evening|night)\b"#) { g in
            guard rule == nil else { return false }
            rule = .daily
            switch g[1] {
            case "morning": time = (9, 0)
            case "afternoon": time = (15, 0)
            case "evening": time = (18, 0)
            default: time = (20, 0)
            }
            return true
        }
        take(#"\b(?:every\s+day|each\s+day|daily)\b"#) { _ in
            guard rule == nil else { return false }
            rule = .daily
            return true
        }
        take(#"\bevery\s+other\s+day\b"#) { _ in
            guard rule == nil else { return false }
            rule = .every(2)
            return true
        }
        take(#"\b(?:every\s+weekday|(?:on\s+)?weekdays)\b"#) { _ in
            guard rule == nil else { return false }
            rule = .weekdaysOnly
            return true
        }
        take(#"\b(\d{1,3})\s+days?\s+after\s+(?:done|finishing|completion|completing)\b"#) { g in
            guard rule == nil, let n = g[1].flatMap(Int.init), n > 0 else { return false }
            rule = .afterDone(n)
            return true
        }
        take(#"\bevery\s+(\d{1,3})\s+(days?|weeks?)\b"#) { g in
            guard rule == nil, let n = g[1].flatMap(Int.init), n > 0, let unit = g[2] else { return false }
            rule = .every(unit.hasPrefix("w") ? n * 7 : n)
            return true
        }
        take(#"\b(?:every\s+week|weekly)\b"#) { _ in
            guard rule == nil else { return false }
            rule = RepeatRule(.weekly)  // the weekday comes from the first due date
            return true
        }
        take(#"\b(?:every\s+month|monthly)(?:\s+on\s+the\s+(\d{1,2})(?:st|nd|rd|th)?)?\b"#) { g in
            guard rule == nil else { return false }
            if let d = g[1].flatMap(Int.init), (1...31).contains(d) {
                rule = .monthly(on: d)
            } else {
                rule = RepeatRule(.monthly, interval: monthlyFromDueMarker)  // day from the first due date
            }
            return true
        }

        // 1. Relative: "in 20 min", "in 2 hours", "in 3 days", "in a week".
        take(#"\bin\s+(\d{1,3}|an?|one|two|three|four|five|six|ten|fifteen|twenty|thirty|half an)\s*(minutes?|mins?|m|hours?|hrs?|h|days?|d|weeks?|wks?|w)\b"#) { g in
            guard relative == nil, let amount = number(g[1]), let unit = g[2] else { return false }
            // "in a minute" is a figure of speech, not a time.
            if (g[1] == "a" || g[1] == "an"), unit.first == "m" { return false }
            let seconds: Double
            switch unit.first {
            case "m": seconds = 60
            case "h": seconds = 3600
            case "d": seconds = 86_400
            default: seconds = 7 * 86_400
            }
            if g[1] == "half an" {
                relative = now.addingTimeInterval(1800)
            } else if unit.first == "d" || unit.first == "w" {
                // Whole days keep the clock time.
                let days = amount * (unit.first == "d" ? 1 : 7)
                relative = calendar.date(byAdding: .day, value: days, to: now)
            } else {
                relative = now.addingTimeInterval(Double(amount) * seconds)
            }
            return true
        }

        // 2. Parts of the day with a context word ("tomorrow morning").
        take(#"\b(?:(this|in the|today|tomorrow|tmrw|tmr)\s+)(morning|afternoon|evening|night)\b"#) { g in
            guard time == nil, let part = g[2] else { return false }
            switch g[1] {
            case "tomorrow", "tmrw", "tmr": day = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))
            case "today", "this": day = calendar.startOfDay(for: now)
            default: break
            }
            switch part {
            case "morning": time = (9, 0)
            case "afternoon": time = (15, 0)
            case "evening": time = (18, 0)
            default: time = (20, 0)
            }
            return true
        }

        // 3. Day words.
        take(#"\b(?:(?:on|by|due)\s+)?(today|tonight|tomorrow|tmrw|tmr)\b"#) { g in
            guard day == nil, weekday == nil, let word = g[1] else { return false }
            let today = calendar.startOfDay(for: now)
            switch word {
            case "today": day = today
            case "tonight":
                day = today
                if time == nil { time = (20, 0) }
            default: day = calendar.date(byAdding: .day, value: 1, to: today)
            }
            return true
        }

        // 4. Weekdays: full names alone, short names only after on/next/by.
        take(#"\b(?:(on|next|this|by|due)\s+)?(monday|tuesday|wednesday|thursday|friday|saturday|sunday)\b"#) { g in
            guard day == nil, weekday == nil, let name = g[2], let n = weekdayNumber(name) else { return false }
            weekday = (n, g[1] == "next")
            return true
        }
        take(#"\b(on|next|by)\s+(mon|tue|tues|wed|thu|thur|thurs|fri|sat|sun)\b(?=\s*$|\s*[,.;!?]|\s+at\b|\s+@|\s+\d)"#) { g in
            guard day == nil, weekday == nil, let name = g[2], let n = weekdayNumber(name) else { return false }
            weekday = (n, g[1] == "next")
            return true
        }

        // 5. Month and day: "dec 24", "december 24th", "24 dec".
        let months = #"(jan|january|feb|february|mar|march|apr|april|may|jun|june|jul|july|aug|august|sep|sept|september|oct|october|nov|november|dec|december)"#
        let monthFirst = #"\b(?:(?:on|by|due)\s+)?"# + months + #"\s+(\d{1,2})(?:st|nd|rd|th)?\b"#
        take(monthFirst) { g in
            guard day == nil, weekday == nil, let m = monthNumber(g[1]), let d = g[2].flatMap(Int.init) else { return false }
            day = upcoming(month: m, day: d, now: now, calendar: calendar)
            return day != nil
        }
        let dayFirst = #"\b(?:(?:on|by|due)\s+)?(?:the\s+)?(\d{1,2})(?:st|nd|rd|th)?\s+(?:of\s+)?"# + months + #"\b"#
        take(dayFirst) { g in
            guard day == nil, weekday == nil, let m = monthNumber(g[2]), let d = g[1].flatMap(Int.init) else { return false }
            day = upcoming(month: m, day: d, now: now, calendar: calendar)
            return day != nil
        }

        // 6. Times. A bare number is never a time.
        take(#"\b(?:at\s+|@\s*)?(noon|midday|midnight)\b"#) { g in
            guard time == nil else { return false }
            time = g[1] == "midnight" ? (23, 59) : (12, 0)
            return true
        }
        take(#"(?:\bat\s+|@\s*|\b)(\d{1,2})(?::(\d{2}))?\s*(am|pm|a\.m\.|p\.m\.)(?=$|[\s,.;!?)])"#) { g in
            guard time == nil, let h = g[1].flatMap(Int.init) else { return false }
            let minute = g[2].flatMap(Int.init) ?? 0
            guard (1...12).contains(h), (0...59).contains(minute), let suffix = g[3] else { return false }
            let pm = suffix.hasPrefix("p")
            time = ((h % 12) + (pm ? 12 : 0), minute)
            return true
        }
        take(#"(?:\bat\s+|@\s*)(\d{1,2})(?::(\d{2}))?\b"#) { g in
            guard time == nil, let h = g[1].flatMap(Int.init) else { return false }
            let minute = g[2].flatMap(Int.init) ?? 0
            guard (0...23).contains(h), (0...59).contains(minute) else { return false }
            // "at 2" means 2 PM; "at 9" means 9 AM; 24-hour times stand.
            time = ((1...7).contains(h) ? h + 12 : h, minute)
            return true
        }
        take(#"\b(\d{1,2}):(\d{2})\b"#) { g in
            guard time == nil, let h = g[1].flatMap(Int.init), let minute = g[2].flatMap(Int.init),
                  (0...23).contains(h), (0...59).contains(minute) else { return false }
            time = ((1...7).contains(h) ? h + 12 : h, minute)
            return true
        }

        guard !removed.isEmpty else { return nil }

        // Work out the moment.
        var due: Date
        if let rule, relative == nil, day == nil, weekday == nil {
            // A repeat with no starting day starts at its next occurrence.
            let (h, m) = time ?? (defaultHour, 0)
            var probe = rule
            if probe.kind == .weekly, probe.weekdays.isEmpty { probe = .daily }
            if monthlyFromDue(rule) { probe = .daily }
            guard let first = probe.firstOccurrence(now: now, calendar: calendar, hour: h, minute: m) else { return nil }
            due = first
        } else if let relative {
            due = relative
        } else {
            let today = calendar.startOfDay(for: now)
            var baseDay = day
            if let weekday {
                baseDay = next(weekday: weekday.number, after: today, includeToday: !weekday.next, calendar: calendar)
                if !weekday.next, let base = baseDay, base == today {
                    let (h, m) = time ?? (defaultHour, 0)
                    if let candidate = calendar.date(bySettingHour: h, minute: m, second: 0, of: base), candidate <= now {
                        baseDay = calendar.date(byAdding: .day, value: 7, to: base)
                    }
                }
            }
            if let baseDay {
                let (h, m) = time ?? (defaultHour, 0)
                guard let date = calendar.date(bySettingHour: h, minute: m, second: 0, of: baseDay) else { return nil }
                due = date
            } else if let time {
                guard let todayAt = calendar.date(bySettingHour: time.hour, minute: time.minute, second: 0, of: today) else { return nil }
                due = todayAt > now ? todayAt : (calendar.date(byAdding: .day, value: 1, to: todayAt) ?? todayAt)
            } else {
                return nil
            }
        }

        // A weekly or monthly repeat with no day of its own takes the first
        // due date's.
        if var r = rule {
            if r.kind == .weekly, r.weekdays.isEmpty {
                r = .weekly(on: [calendar.component(.weekday, from: due)])
            }
            if r.kind == .monthly, monthlyFromDue(r) {
                r = .monthly(on: calendar.component(.day, from: due))
            }
            rule = r
        }

        // Take the phrase out of the text.
        var title = text
        for range in removed.sorted(by: { $0.location > $1.location }) {
            title = (title as NSString).replacingCharacters(in: range, with: " ")
        }
        title = tidy(title)
        guard !title.isEmpty else { return nil }

        let phrase = removed
            .sorted { $0.location < $1.location }
            .map { ns.substring(with: $0).trimmingCharacters(in: .whitespaces) }
            .joined(separator: " ")
        return ParsedCapture(title: title, dueAt: due, phrase: phrase, repeatRule: rule)
    }

    /// The monthly rule above was made with `dayOfMonth: 0`, which `RepeatRule`
    /// clamps to 1; the marker is kept in `interval` instead.
    static func monthlyFromDue(_ rule: RepeatRule) -> Bool {
        rule.kind == .monthly && rule.interval == monthlyFromDueMarker
    }
    static let monthlyFromDueMarker = 99

    // MARK: - Helpers

    /// Collapses spaces and drops connecting words and punctuation left
    /// dangling at the end ("call mom at" -> "call mom").
    static func tidy(_ text: String) -> String {
        var words = text
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
        let dangling: Set<String> = ["at", "on", "by", "due", "in", "for", "@", ",", "-", "–", "the"]
        while let last = words.last, dangling.contains(last.lowercased()) { words.removeLast() }
        var result = words.joined(separator: " ")
        while let last = result.last, ",;-–".contains(last) {
            result.removeLast()
            result = result.trimmingCharacters(in: .whitespaces)
        }
        return result
    }

    static func number(_ word: String?) -> Int? {
        guard let word else { return nil }
        if let n = Int(word) { return n }
        switch word {
        case "a", "an", "one": return 1
        case "two": return 2
        case "three": return 3
        case "four": return 4
        case "five": return 5
        case "six": return 6
        case "ten": return 10
        case "fifteen": return 15
        case "twenty": return 20
        case "thirty": return 30
        case "half an": return 30
        default: return nil
        }
    }

    /// Gregorian weekday numbers: Sunday 1 … Saturday 7.
    static func weekdayNumber(_ name: String) -> Int? {
        switch String(name.prefix(3)) {
        case "sun": 1
        case "mon": 2
        case "tue": 3
        case "wed": 4
        case "thu": 5
        case "fri": 6
        case "sat": 7
        default: nil
        }
    }

    static func monthNumber(_ name: String?) -> Int? {
        guard let name else { return nil }
        let names = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
        return names.firstIndex(of: String(name.prefix(3))).map { $0 + 1 }
    }

    static func upcoming(month: Int, day: Int, now: Date, calendar: Calendar) -> Date? {
        guard (1...31).contains(day) else { return nil }
        let today = calendar.startOfDay(for: now)
        let year = calendar.component(.year, from: now)
        for y in [year, year + 1] {
            var parts = DateComponents()
            parts.year = y; parts.month = month; parts.day = day
            guard let date = calendar.date(from: parts),
                  calendar.component(.month, from: date) == month else { return nil }  // no Feb 31
            if date >= today { return date }
        }
        return nil
    }

    static func next(weekday: Int, after today: Date, includeToday: Bool, calendar: Calendar) -> Date? {
        let current = calendar.component(.weekday, from: today)
        var ahead = (weekday - current + 7) % 7
        if ahead == 0 && !includeToday { ahead = 7 }
        return calendar.date(byAdding: .day, value: ahead, to: today)
    }
}
