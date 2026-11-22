import Foundation

/// What the Mac can tell us about whether the user is at it.
public struct PresenceSample: Equatable, Sendable {
    /// The screen is locked (or the user's session isn't on the console).
    public var screenLocked: Bool
    /// Seconds since the last keyboard or mouse input.
    public var idleSeconds: TimeInterval

    public init(screenLocked: Bool, idleSeconds: TimeInterval) {
        self.screenLocked = screenLocked
        self.idleSeconds = idleSeconds
    }
}

/// Where presence comes from. The app's real source reads `CGEventSource` and
/// `CGSession` (no permission needed); tests script it. Returning nil means
/// "can't tell", which counts as present: a missed nudge is the worse failure.
public protocol IdleSource {
    func sample() -> PresenceSample?
}

/// What to do with a due nudge given the user's presence.
public enum PresenceTreatment: Equatable, Sendable {
    /// Deliver and count it as normal.
    case deliver
    /// Deliver (sound and all) but don't count the previous nudge as ignored.
    case deliverUncounted
    /// Don't deliver; wait for the user to come back.
    case hold
}

/// The two presence thresholds. Boundaries belong to the lower band, so exactly
/// the threshold is still "present" (or still "within reach").
///
/// - Alert: held when locked or idle over `alertIdleThreshold`.
/// - Urgent: idle up to `alertIdleThreshold` is delivered and counted; over it
///   and up to `urgentIdleThreshold` it is delivered with sound but not counted;
///   held only when locked or idle over `urgentIdleThreshold`.
public struct PresencePolicy: Equatable, Sendable {
    public var alertIdleThreshold: TimeInterval
    public var urgentIdleThreshold: TimeInterval

    public init(alertIdleThreshold: TimeInterval = 5 * 60, urgentIdleThreshold: TimeInterval = 30 * 60) {
        self.alertIdleThreshold = alertIdleThreshold
        self.urgentIdleThreshold = urgentIdleThreshold
    }

    /// The shipped values (5 and 30 minutes).
    public static let standard = PresencePolicy()

    public func treatment(for priority: Priority, sample: PresenceSample?) -> PresenceTreatment {
        guard let sample, sample.idleSeconds.isFinite else { return .deliver }
        if sample.screenLocked { return priority == .normal ? .deliver : .hold }
        let idle = max(sample.idleSeconds, 0)
        switch priority {
        case .normal:
            return .deliver
        case .alert:
            return idle <= alertIdleThreshold ? .deliver : .hold
        case .urgent:
            if idle <= alertIdleThreshold { return .deliver }
            return idle <= urgentIdleThreshold ? .deliverUncounted : .hold
        }
    }
}

/// The result of one `NudgeEngine.run()`.
public struct NudgeRun: Equatable, Sendable {
    /// The nudges that were applied (and saved), most urgent first.
    public var nudges: [Nudge]
    /// What the app should do about them.
    public var plan: DeliveryPlan
    /// The presence reading used, or nil if the source couldn't tell.
    public var sample: PresenceSample?
    /// Items still held back because the user isn't reachable.
    public var held: Set<PsstItem.ID>

    public static let idle = NudgeRun(nudges: [], plan: .nothing, sample: nil, held: [])
}

/// When the app should next run the engine.
public enum NudgeWake: Equatable, Sendable {
    /// The next item is due then.
    case at(Date)
    /// Something is being held for the user. Look again then (never later than
    /// the next item that isn't held).
    case poll(at: Date)
    /// Nothing will ever be due until something changes.
    case none
}

/// Decides whether, and how, to nudge, given the clock, the items and the
/// user's presence. No UI, no system calls: the app feeds it an `IdleSource` and
/// carries out the plan it returns.
///
/// A due item is held, not nudged, while the user is unreachable. Held items are
/// remembered by id; when the user is back, their nudge is delivered once and
/// does not count anything as ignored (however short the absence was).
@MainActor
public final class NudgeEngine {
    /// How often to look again while something is held.
    public static let presencePollInterval: TimeInterval = 10

    private let store: ItemStore
    private let idle: IdleSource
    private let policy: PresencePolicy
    private var heldIDs: Set<PsstItem.ID> = []

    public init(store: ItemStore, idleSource: IdleSource, policy: PresencePolicy = .standard) {
        self.store = store
        self.idle = idleSource
        self.policy = policy
    }

    /// Items currently held back (for logging).
    public var heldItemIDs: Set<PsstItem.ID> { heldIDs }

    /// Processes whatever is due. Call from the timer, on wake, on unlock, on a
    /// clock change, at launch and from the safety heartbeat.
    public func run() -> NudgeRun {
        store.repairClocks()

        let due = store.dueItems()
        let dueIDs = Set(due.map(\.id))
        guard !due.isEmpty else {
            heldIDs.removeAll()
            return .idle
        }

        let sample = idle.sample()
        var deferring = Set<Priority>()
        var uncounting = Set<Priority>()
        for priority in Set(due.map(\.priority)) {
            switch policy.treatment(for: priority, sample: sample) {
            case .deliver: break
            case .deliverUncounted: uncounting.insert(priority)
            case .hold: deferring.insert(priority)
            }
        }

        let stillHeld = Set(due.filter { deferring.contains($0.priority) }.map(\.id))
        // Held earlier, due now, and no longer held: forgiven. Ids whose item was
        // answered, finished or dropped meanwhile aren't due, so they fall away
        // here and can never forgive a later nudge.
        let forgiving = heldIDs.intersection(dueIDs).subtracting(stillHeld)

        let nudges = store.processDueNudges(
            NudgeContext(deferring: deferring, uncounting: uncounting, forgiving: forgiving))
        heldIDs = stillHeld
        return NudgeRun(
            nudges: nudges,
            plan: NudgeDelivery.plan(for: nudges),
            sample: sample,
            held: stillHeld
        )
    }

    /// When to run next. Held items are left out of the "next due" date (they are
    /// already overdue, so including them would spin the timer).
    public func nextWake() -> NudgeWake {
        let current = store.currentDate()
        let held = store.dueItems().filter { heldIDs.contains($0.id) }
        let heldPriorities = Set(held.map(\.priority))
        let next = store.nextNudgeDate(context: NudgeContext(deferring: heldPriorities))

        if held.isEmpty {
            return next.map(NudgeWake.at) ?? .none
        }
        let poll = current.addingTimeInterval(Self.presencePollInterval)
        return .poll(at: min(poll, next ?? poll))
    }
}
