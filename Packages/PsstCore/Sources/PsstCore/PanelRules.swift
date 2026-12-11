import Foundation

/// The countdown indicator: how long until the next nudge of anything on
/// screen.
public struct Countdown: Equatable, Sendable {
    public let itemID: PsstItem.ID
    /// When the next nudge is due.
    public let due: Date
    /// 1 just after a nudge, draining to 0 when the next is due.
    public let fractionRemaining: Double
    public let secondsLeft: TimeInterval

    /// The soonest nudge among active, unsnoozed items that nudge, or nil.
    public static func next(items: [PsstItem], settings: NudgeSettings, now: Date) -> Countdown? {
        var best: Countdown?
        for item in items where item.isActive && !item.isSnoozed(at: now) {
            guard let interval = settings.interval(for: item.priority),
                  let due = NudgeScheduler.nextDueDate(for: item, settings: settings) else { continue }
            let left = max(due.timeIntervalSince(now), 0)
            let fraction = min(max(left / interval, 0), 1)
            if best == nil || due < best!.due {
                best = Countdown(itemID: item.id, due: due, fractionRemaining: fraction, secondsLeft: left)
            }
        }
        return best
    }

    /// "Next nudge in 12 min", "Next nudge in under a minute", "Next nudge now".
    public var text: String {
        if secondsLeft <= 0 { return "Next nudge now" }
        if secondsLeft < 60 { return "Next nudge in under a minute" }
        let minutes = Int((secondsLeft / 60).rounded(.up))
        if minutes < 60 { return "Next nudge in \(minutes) min" }
        let hours = minutes / 60, rest = minutes % 60
        return rest == 0 ? "Next nudge in \(hours) h" : "Next nudge in \(hours) h \(rest) min"
    }

    /// For the dots style: how many of `total` dots are still lit.
    public func litDots(of total: Int) -> Int {
        guard total > 0 else { return 0 }
        return Int((fractionRemaining * Double(total)).rounded(.up))
    }
}

/// A shorter "Up next" list, so the panel isn't a wall of guilt.
public enum UpNext {
    /// The rows to show and how many are hidden behind "N more". `limit` 0
    /// shows everything. An item with an unanswered nudge is always shown,
    /// whatever its place: a pulsing item must never be hidden.
    public static func split(_ rest: [PsstItem], limit: Int, expanded: Bool) -> (shown: [PsstItem], hidden: Int) {
        guard limit > 0, !expanded, rest.count > limit else { return (rest, 0) }
        let shown = rest.enumerated().filter { $0.offset < limit || $0.element.showsAwaitingMark }.map(\.element)
        return (shown, rest.count - shown.count)
    }
}
