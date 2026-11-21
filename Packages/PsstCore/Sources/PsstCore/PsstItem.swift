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

    /// When Psst last nudged about this item.
    public var lastNudgedAt: Date?

    /// True while the most recent nudge has had no response from the user.
    public var awaitingAcknowledgement: Bool

    /// Consecutive nudges the user ignored. Reset by any response.
    public var ignoredNudges: Int

    /// Set when an Alert was automatically promoted to Urgent.
    public var escalatedAt: Date?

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
    }

    public var isActive: Bool { status == .active }

    public func isSnoozed(at now: Date) -> Bool {
        guard let until = snoozedUntil else { return false }
        return until > now
    }
}
