import Foundation

/// How hard Psst nudges the user about an item.
public enum Priority: String, Codable, CaseIterable, Comparable, Sendable {
    case normal
    case alert
    case urgent

    private var rank: Int {
        switch self {
        case .normal: 0
        case .alert: 1
        case .urgent: 2
        }
    }

    public static func < (lhs: Priority, rhs: Priority) -> Bool {
        lhs.rank < rhs.rank
    }
}

/// A single captured thought.
///
/// Items are never deleted: finishing or dropping one only changes `status`,
/// so nothing a user captured can vanish from the data file.
public struct PsstItem: Identifiable, Codable, Equatable, Sendable {
    public enum Status: String, Codable, Sendable {
        case active
        case done
        case dropped
    }

    public var id: UUID
    public var title: String
    public var priority: Priority
    public var status: Status
    public var createdAt: Date

    /// When the item was marked done or dropped.
    public var resolvedAt: Date?

    /// Hidden and silent until this time. Set by Snooze and by "Later".
    public var snoozedUntil: Date?

    /// When Psst last nudged about this item. It is also the start of the repeat
    /// clock: the store sets it to "now" when an item is reopened or its priority
    /// is raised, so those start a fresh interval instead of nudging at once.
    public var lastNudgedAt: Date?

    /// True while the most recent nudge has not been answered. Answered means
    /// Done, Snooze or a priority change. "Got it" does not clear it.
    public var awaitingAcknowledgement: Bool

    /// Consecutive nudges the user ignored. Reset by Done, Snooze or a priority
    /// change, never by "Got it".
    public var ignoredNudges: Int

    /// Set when an Alert was automatically promoted to Urgent (the time of the
    /// promotion). Urgent escalation (louder, pulsing) is derived from
    /// `ignoredNudges`, not stored.
    public var escalatedAt: Date?

    /// When the user last pressed "Got it" on an Alert. It only quiets the nudge
    /// in view; see `showsAwaitingMark`. Optional, so files written before it
    /// existed still decode.
    public var gotItAt: Date?

    public init(
        id: UUID = UUID(),
        title: String,
        priority: Priority = .normal,
        createdAt: Date
    ) {
        self.id = id
        self.title = title
        self.priority = priority
        self.status = .active
        self.createdAt = createdAt
        self.resolvedAt = nil
        self.snoozedUntil = nil
        self.lastNudgedAt = nil
        self.awaitingAcknowledgement = false
        self.ignoredNudges = 0
        self.escalatedAt = nil
        self.gotItAt = nil
    }

    public var isActive: Bool { status == .active }

    /// True while the latest nudge is waiting for the user and has not been
    /// quieted with "Got it". Derived, so a new nudge brings the mark back.
    public var showsAwaitingMark: Bool {
        guard awaitingAcknowledgement else { return false }
        if let gotItAt, let lastNudgedAt, gotItAt >= lastNudgedAt { return false }
        return true
    }

    public func isSnoozed(at now: Date) -> Bool {
        guard let until = snoozedUntil else { return false }
        return until > now
    }
}
