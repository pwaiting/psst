import Foundation

/// User-configurable timing for nudges.
public struct NudgeSettings: Codable, Equatable, Sendable {
    /// Seconds between repeats of an Alert item.
    public var alertInterval: TimeInterval
    /// Seconds between repeats of an Urgent item.
    public var urgentInterval: TimeInterval
    /// How many ignored nudges promote an Alert to Urgent.
    public var escalationThreshold: Int

    public init(
        alertInterval: TimeInterval = 30 * 60,
        urgentInterval: TimeInterval = 10 * 60,
        escalationThreshold: Int = 3
    ) {
        self.alertInterval = alertInterval
        self.urgentInterval = urgentInterval
        self.escalationThreshold = escalationThreshold
    }

    func interval(for priority: Priority) -> TimeInterval? {
        switch priority {
        case .normal: nil
        case .alert: max(alertInterval, 1)
        case .urgent: max(urgentInterval, 1)
        }
    }
}

/// An instruction to the app layer: make some noise about this item.
public struct Nudge: Equatable, Sendable {
    public let itemID: PsstItem.ID
    /// The item's priority at the moment of the nudge (after any escalation).
    public let priority: Priority
    /// True if this nudge is the one that promoted an Alert to Urgent.
    public let escalated: Bool
}

/// Pure nudge logic. Holds no state and never reads the clock: callers pass
/// `now`, which keeps everything deterministic and testable.
///
/// Rules:
/// - Normal items are never nudged.
/// - Alert and Urgent items nudge as soon as they are due, then repeat at their
///   interval until the user responds.
/// - A nudge that is still unanswered when the next one is due counts as
///   ignored. Reaching the threshold promotes an Alert to Urgent.
/// - Responding (acknowledge, snooze, priority change) clears the ignore count.
/// - A long gap (the Mac asleep) produces one nudge, not a backlog, and does
///   not count as ignoring anything.
public enum NudgeScheduler {

    /// When this item next needs a nudge, or nil if it never will.
    public static func nextDueDate(for item: PsstItem, settings: NudgeSettings) -> Date? {
        guard item.isActive, let interval = settings.interval(for: item.priority) else {
            return nil
        }
        if let snoozedUntil = item.snoozedUntil {
            return snoozedUntil
        }
        if let last = item.lastNudgedAt {
            return last.addingTimeInterval(interval)
        }
        return item.createdAt
    }

    /// The earliest time any item needs a nudge. Use it to arm a single timer.
    public static func nextDueDate(for items: [PsstItem], settings: NudgeSettings) -> Date? {
        items.compactMap { nextDueDate(for: $0, settings: settings) }.min()
    }

    /// Applies a nudge to the item if it is due, mutating its bookkeeping.
    public static func process(
        _ item: inout PsstItem,
        now: Date,
        settings: NudgeSettings
    ) -> Nudge? {
        guard let due = nextDueDate(for: item, settings: settings), due <= now else {
            return nil
        }

        if item.awaitingAcknowledgement {
            item.ignoredNudges += 1
        }

        var escalated = false
        if item.priority == .alert, item.ignoredNudges >= settings.escalationThreshold {
            item.priority = .urgent
            item.escalatedAt = now
            item.ignoredNudges = 0
            escalated = true
        }

        item.lastNudgedAt = now
        item.snoozedUntil = nil
        item.awaitingAcknowledgement = true
        return Nudge(itemID: item.id, priority: item.priority, escalated: escalated)
    }

    /// Applies every due nudge. Returns them most urgent first.
    public static func process(
        _ items: inout [PsstItem],
        now: Date,
        settings: NudgeSettings
    ) -> [Nudge] {
        var nudges: [Nudge] = []
        for index in items.indices {
            if let nudge = process(&items[index], now: now, settings: settings) {
                nudges.append(nudge)
            }
        }
        return nudges.sorted { $0.priority > $1.priority }
    }

    /// The user has seen the nudge ("Got it"). The item waits for its next repeat.
    public static func acknowledge(_ item: inout PsstItem) {
        item.awaitingAcknowledgement = false
        item.ignoredNudges = 0
    }
}
