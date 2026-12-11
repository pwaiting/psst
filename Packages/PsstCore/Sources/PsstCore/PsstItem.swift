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

    /// How many times the user has pushed this item back: each Snooze, and
    /// each morning it was carried over (Keep or Later). At
    /// `PsstItem.rethinkThreshold` the card gently offers other ways out.
    /// "Keep going" or committing to a real time resets it.
    public var deferrals: Int

    /// When the item is due (from "tomorrow at 2pm" at capture, M8). Until then
    /// it waits out of sight, like a snooze; at that time it nudges once by its
    /// priority and then repeats as usual.
    public var dueAt: Date?

    /// How the item repeats (M9), or nil.
    public var repeatRule: RepeatRule?

    /// For a repeat's next occurrence: the occurrence whose Done (or Drop)
    /// created it. Lets Undo take the new copy back.
    public var spawnedFrom: UUID?

    /// An optional small first step, typed by the user (M10): "open the tax
    /// folder". Shown bigger than the title, because it is what to do next.
    public var firstStep: String?

    /// While a Start block runs (M10): when it ends. The item's nudges pause
    /// until then; at the end Psst asks Done, More time or Stuck.
    public var focusUntil: Date?

    /// Where an imported item came from (M11), e.g. "reminders:<id>". Stops a
    /// reminder being imported twice if Psst quit between saving it and
    /// ticking it off in Reminders.
    public var sourceID: String?

    /// Pushed back this many times, the card asks if something else would help.
    public static let rethinkThreshold = 3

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
        self.deferrals = 0
        self.dueAt = nil
        self.repeatRule = nil
        self.spawnedFrom = nil
        self.firstStep = nil
        self.focusUntil = nil
        self.sourceID = nil
    }

    // Decoding is written out so that every field added after the first
    // release is optional in the file: a file written by an older Psst always
    // opens, and nothing in it is lost.
    private enum CodingKeys: String, CodingKey {
        case id, title, priority, status, createdAt, resolvedAt, snoozedUntil
        case lastNudgedAt, awaitingAcknowledgement, ignoredNudges, escalatedAt, gotItAt
        case deferrals, dueAt, repeatRule, spawnedFrom, firstStep, focusUntil, sourceID
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        priority = try c.decode(Priority.self, forKey: .priority)
        status = try c.decode(Status.self, forKey: .status)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        resolvedAt = try c.decodeIfPresent(Date.self, forKey: .resolvedAt)
        snoozedUntil = try c.decodeIfPresent(Date.self, forKey: .snoozedUntil)
        lastNudgedAt = try c.decodeIfPresent(Date.self, forKey: .lastNudgedAt)
        awaitingAcknowledgement = try c.decodeIfPresent(Bool.self, forKey: .awaitingAcknowledgement) ?? false
        ignoredNudges = try c.decodeIfPresent(Int.self, forKey: .ignoredNudges) ?? 0
        escalatedAt = try c.decodeIfPresent(Date.self, forKey: .escalatedAt)
        gotItAt = try c.decodeIfPresent(Date.self, forKey: .gotItAt)
        deferrals = try c.decodeIfPresent(Int.self, forKey: .deferrals) ?? 0
        dueAt = try c.decodeIfPresent(Date.self, forKey: .dueAt)
        // A rule this version doesn't understand is dropped, never the item.
        repeatRule = (try? c.decodeIfPresent(RepeatRule.self, forKey: .repeatRule)) ?? nil
        spawnedFrom = (try? c.decodeIfPresent(UUID.self, forKey: .spawnedFrom)) ?? nil
        firstStep = try c.decodeIfPresent(String.self, forKey: .firstStep)
        focusUntil = try c.decodeIfPresent(Date.self, forKey: .focusUntil)
        sourceID = try c.decodeIfPresent(String.self, forKey: .sourceID)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(title, forKey: .title)
        try c.encode(priority, forKey: .priority)
        try c.encode(status, forKey: .status)
        try c.encode(createdAt, forKey: .createdAt)
        try c.encodeIfPresent(resolvedAt, forKey: .resolvedAt)
        try c.encodeIfPresent(snoozedUntil, forKey: .snoozedUntil)
        try c.encodeIfPresent(lastNudgedAt, forKey: .lastNudgedAt)
        try c.encode(awaitingAcknowledgement, forKey: .awaitingAcknowledgement)
        try c.encode(ignoredNudges, forKey: .ignoredNudges)
        try c.encodeIfPresent(escalatedAt, forKey: .escalatedAt)
        try c.encodeIfPresent(gotItAt, forKey: .gotItAt)
        try c.encode(deferrals, forKey: .deferrals)
        try c.encodeIfPresent(dueAt, forKey: .dueAt)
        try c.encodeIfPresent(repeatRule, forKey: .repeatRule)
        try c.encodeIfPresent(spawnedFrom, forKey: .spawnedFrom)
        try c.encodeIfPresent(firstStep, forKey: .firstStep)
        try c.encodeIfPresent(focusUntil, forKey: .focusUntil)
        try c.encodeIfPresent(sourceID, forKey: .sourceID)
    }

    /// True once the user has pushed this item back often enough that the card
    /// offers to rethink it (pick a real time, drop it, or keep going).
    public var offersRethink: Bool {
        isActive && deferrals >= Self.rethinkThreshold
    }

    public var isActive: Bool { status == .active }

    /// True while the latest nudge is waiting for the user and has not been
    /// quieted with "Got it". Derived, so a new nudge brings the mark back.
    public var showsAwaitingMark: Bool {
        guard awaitingAcknowledgement else { return false }
        if let gotItAt, let lastNudgedAt, gotItAt >= lastNudgedAt { return false }
        return true
    }

    /// A Start block is running.
    public func isFocusing(at now: Date) -> Bool {
        guard isActive, let focusUntil else { return false }
        return focusUntil > now
    }

    /// A Start block has ended and is waiting for Done, More time or Stuck.
    public func isCheckInDue(at now: Date) -> Bool {
        guard isActive, let focusUntil else { return false }
        return focusUntil <= now
    }

    /// Waiting for a due time that hasn't come yet (and hasn't been nudged).
    public func isScheduled(at now: Date) -> Bool {
        guard let dueAt, dueAt > now else { return false }
        return (lastNudgedAt ?? .distantPast) < dueAt
    }

    /// Out of sight for now: snoozed, or scheduled for later.
    public func isWaiting(at now: Date) -> Bool {
        isSnoozed(at: now) || isScheduled(at: now)
    }

    /// When a waiting item comes back: the snooze end, else the due time.
    public func returnsAt(now: Date) -> Date? {
        if isSnoozed(at: now) { return snoozedUntil }
        if isScheduled(at: now) { return dueAt }
        return nil
    }

    public func isSnoozed(at now: Date) -> Bool {
        guard let until = snoozedUntil else { return false }
        return until > now
    }
}
