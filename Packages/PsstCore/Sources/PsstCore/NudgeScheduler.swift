import Foundation

/// User-configurable timing for nudges. Defaults live here until Settings (M7).
public struct NudgeSettings: Codable, Equatable, Sendable {
    /// Seconds between repeats of an Alert item.
    public var alertInterval: TimeInterval
    /// Seconds between repeats of an Urgent item.
    public var urgentInterval: TimeInterval
    /// How many ignored nudges promote an Alert to Urgent, and how many escalate
    /// an Urgent (louder sound, pulse).
    public var escalationThreshold: Int
    /// A nudge delivered more than this long after it was due is "late": the
    /// Mac was asleep, Psst wasn't running, or it was held. A late nudge is
    /// delivered once but never counts the previous nudge as ignored.
    public var lateTolerance: TimeInterval
    /// A pass also delivers anything due within this many seconds, so items that
    /// come due close together (Alert 30 min and Urgent 10 min line up every
    /// half hour) get one slide-in and one sound, not two a second apart. The
    /// early ones are nudged slightly ahead of schedule and repeat from then.
    public var coalescingWindow: TimeInterval

    public init(
        alertInterval: TimeInterval = 30 * 60,
        urgentInterval: TimeInterval = 10 * 60,
        escalationThreshold: Int = 3,
        lateTolerance: TimeInterval = 120,
        coalescingWindow: TimeInterval = 10
    ) {
        self.alertInterval = alertInterval
        self.urgentInterval = urgentInterval
        self.escalationThreshold = escalationThreshold
        self.lateTolerance = lateTolerance
        self.coalescingWindow = coalescingWindow
    }

    func interval(for priority: Priority) -> TimeInterval? {
        switch priority {
        case .normal: nil
        case .alert: max(alertInterval, 1)
        case .urgent: max(urgentInterval, 1)
        }
    }
}

/// How loud and insistent an Urgent nudge is. Alerts are always standard.
public enum NudgeIntensity: Int, Comparable, Sendable {
    case standard
    /// An Urgent item that has been ignored `escalationThreshold` times:
    /// louder sound, and the item pulses.
    case escalated

    public static func < (lhs: NudgeIntensity, rhs: NudgeIntensity) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

/// What the app knows about the user for one processing pass. The nudge engine
/// builds it from presence; the scheduler only follows it.
public struct NudgeContext: Equatable, Sendable {
    /// Priorities that must not nudge now (the user isn't reachable). Their items
    /// are left completely untouched and are left out of the next wake date, so
    /// a held item can't make a timer fire in a loop. Once released they are
    /// overdue and deliver once.
    public var deferring: Set<Priority>
    /// Priorities that are delivered but must not count the previous nudge as
    /// ignored (an Urgent while the user is idle but probably within reach).
    public var uncounting: Set<Priority>
    /// Items that were held earlier. Their nudge, now that it is delivered, must
    /// not count anything as ignored, however briefly they were held.
    public var forgiving: Set<PsstItem.ID>
    /// Items due within this many seconds after "now" are processed in this
    /// pass too (see `NudgeSettings.coalescingWindow`). Zero means only items
    /// already due.
    public var lookahead: TimeInterval

    public init(
        deferring: Set<Priority> = [],
        uncounting: Set<Priority> = [],
        forgiving: Set<PsstItem.ID> = [],
        lookahead: TimeInterval = 0
    ) {
        self.deferring = deferring
        self.uncounting = uncounting
        self.forgiving = forgiving
        self.lookahead = max(lookahead, 0)
    }

    /// Nobody is holding anything back: every nudge is delivered and counted.
    public static let none = NudgeContext()
}

/// An instruction to the app layer: make some noise about this item.
public struct Nudge: Equatable, Sendable {
    public let itemID: PsstItem.ID
    /// The item's priority at the moment of the nudge (after any promotion).
    public let priority: Priority
    public let intensity: NudgeIntensity
    /// True if this nudge is the one that promoted an Alert to Urgent.
    public let promoted: Bool
    /// True if the nudge came later than `lateTolerance` after it was due.
    public let wasLate: Bool
    /// True if this nudge did not count the previous one as ignored, for any
    /// reason: late, previously held, or delivered in an "uncounting" band.
    public let uncounted: Bool
}

/// Pure nudge logic. Holds no state and never reads the clock: callers pass
/// `now`, which keeps everything deterministic and testable.
///
/// Rules:
/// - Normal items are never nudged.
/// - The repeat clock starts at capture (capture itself is a silent
///   confirmation, not a nudge), so the first nudge is one interval later. A
///   snooze nudges when it ends, then repeats from that nudge.
/// - A nudge that is still unanswered when the next one is due counts as
///   ignored. An Alert ignored `escalationThreshold` times is promoted to
///   Urgent (and its count restarts). An Urgent ignored that many times is
///   escalated: its nudges become louder and the item pulses.
/// - Only an answer (Done, Snooze, priority change) clears the ignore count.
///   "Got it" quiets the nudge in view but does not.
/// - A late nudge (the Mac slept, Psst wasn't running) is delivered once and
///   doesn't count anything as ignored; the next one is a full interval later,
///   so a gap never produces a backlog or a burst.
public enum NudgeScheduler {

    /// When this item next needs a nudge, or nil if it never will (or its
    /// priority is being held back by `context`).
    public static func nextDueDate(
        for item: PsstItem,
        settings: NudgeSettings,
        context: NudgeContext = .none
    ) -> Date? {
        guard item.isActive, !context.deferring.contains(item.priority),
              let interval = settings.interval(for: item.priority) else {
            return nil
        }
        if let snoozedUntil = item.snoozedUntil {
            return snoozedUntil
        }
        // A Start block pauses the item's nudges until it ends; the end is the
        // check-in nudge.
        if let focusUntil = item.focusUntil, (item.lastNudgedAt ?? .distantPast) < focusUntil {
            return focusUntil
        }
        // A due time not yet nudged comes first: the item waits silently until
        // then (even past its usual first interval), then nudges and repeats.
        if let dueAt = item.dueAt, (item.lastNudgedAt ?? .distantPast) < dueAt {
            return dueAt
        }
        if let last = item.lastNudgedAt {
            return last.addingTimeInterval(interval)
        }
        return item.createdAt.addingTimeInterval(interval)
    }

    /// The earliest time any item needs a nudge. Use it to arm a single timer.
    public static func nextDueDate(
        for items: [PsstItem],
        settings: NudgeSettings,
        context: NudgeContext = .none
    ) -> Date? {
        items.compactMap { nextDueDate(for: $0, settings: settings, context: context) }.min()
    }

    /// Whether this item's nudges are currently louder and pulsing.
    public static func intensity(for item: PsstItem, settings: NudgeSettings) -> NudgeIntensity {
        item.priority == .urgent && item.ignoredNudges >= settings.escalationThreshold
            ? .escalated
            : .standard
    }

    /// Applies a nudge to the item if it is due, mutating its bookkeeping.
    public static func process(
        _ item: inout PsstItem,
        now: Date,
        settings: NudgeSettings,
        context: NudgeContext = .none
    ) -> Nudge? {
        guard let due = nextDueDate(for: item, settings: settings, context: context),
              due <= now.addingTimeInterval(context.lookahead) else {
            return nil
        }

        let late = now.timeIntervalSince(due) > settings.lateTolerance
        let uncounted = late
            || context.uncounting.contains(item.priority)
            || context.forgiving.contains(item.id)
        if item.awaitingAcknowledgement, !uncounted {
            item.ignoredNudges += 1
        }

        var promoted = false
        if item.priority == .alert, item.ignoredNudges >= settings.escalationThreshold {
            item.priority = .urgent
            item.escalatedAt = now
            item.ignoredNudges = 0
            promoted = true
        }

        item.lastNudgedAt = now
        item.snoozedUntil = nil
        item.awaitingAcknowledgement = true
        return Nudge(
            itemID: item.id,
            priority: item.priority,
            intensity: intensity(for: item, settings: settings),
            promoted: promoted,
            wasLate: late,
            uncounted: uncounted
        )
    }

    /// Applies every due nudge. Returns them most urgent first.
    public static func process(
        _ items: inout [PsstItem],
        now: Date,
        settings: NudgeSettings,
        context: NudgeContext = .none
    ) -> [Nudge] {
        var nudges: [Nudge] = []
        for index in items.indices {
            if let nudge = process(&items[index], now: now, settings: settings, context: context) {
                nudges.append(nudge)
            }
        }
        return nudges.sorted {
            if $0.priority != $1.priority { return $0.priority > $1.priority }
            return $0.intensity > $1.intensity
        }
    }

    /// Repairs repeat clocks after the system clock was set backwards: a
    /// `lastNudgedAt` in the future (or a capture time in the future for an item
    /// never nudged) becomes "now", so the item repeats one interval after the
    /// change rather than staying silent until the old time comes round again.
    /// Returns true if anything changed. Call before processing.
    @discardableResult
    public static func repairClocks(_ items: inout [PsstItem], now: Date) -> Bool {
        var changed = false
        for index in items.indices {
            // A "Got it" stamped in the future would hide the next nudge's
            // waiting mark until the old time came round again.
            if let gotIt = items[index].gotItAt, gotIt > now {
                items[index].gotItAt = now
                changed = true
            }
            if let last = items[index].lastNudgedAt, last > now {
                items[index].lastNudgedAt = now
                changed = true
            } else if items[index].lastNudgedAt == nil, items[index].createdAt > now {
                items[index].lastNudgedAt = now
                changed = true
            }
        }
        return changed
    }

    /// The user answered (Done, Snooze, or a priority change): the ignore count
    /// restarts. Deliberately not public: the only ways to reach it are the
    /// store's Done, Snooze and `setPriority`. "Got it" is a different, weaker
    /// thing (`ItemStore.gotIt`) and never calls this.
    static func answer(_ item: inout PsstItem) {
        item.awaitingAcknowledgement = false
        item.ignoredNudges = 0
        item.gotItAt = nil
    }

    /// Starts a fresh repeat clock at `now` without a nudge.
    static func startClock(_ item: inout PsstItem, at now: Date) {
        item.lastNudgedAt = now
    }
}
