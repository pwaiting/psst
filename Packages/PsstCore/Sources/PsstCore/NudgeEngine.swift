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

/// The two presence thresholds, the same for Alert and Urgent. Boundaries belong
/// to the lower band, so exactly a threshold is still in the band below it.
///
/// - Idle up to `presentThreshold` (5 min): delivered and counted.
/// - Over it, up to `awayThreshold` (30 min): delivered with sound, but not
///   counted as ignored (the user is probably within reach but not looking).
/// - Locked, or idle over `awayThreshold`: held, and delivered once on return.
///
/// Normal items never nudge, so they are never held.
public struct PresencePolicy: Equatable, Sendable {
    public var presentThreshold: TimeInterval
    public var awayThreshold: TimeInterval

    public init(presentThreshold: TimeInterval = 5 * 60, awayThreshold: TimeInterval = 30 * 60) {
        self.presentThreshold = presentThreshold
        self.awayThreshold = awayThreshold
    }

    /// The shipped values (5 and 30 minutes).
    public static let standard = PresencePolicy()

    public func treatment(for priority: Priority, sample: PresenceSample?) -> PresenceTreatment {
        guard priority != .normal else { return .deliver }
        guard let sample, sample.idleSeconds.isFinite else { return .deliver }
        if sample.screenLocked { return .hold }
        let idle = max(sample.idleSeconds, 0)
        if idle <= presentThreshold { return .deliver }
        return idle <= awayThreshold ? .deliverUncounted : .hold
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
    /// True when the pass ran in a quiet period (quiet hours, or later a busy
    /// calendar event): Alerts were held and the plan has no sound.
    public var quiet: Bool = false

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
    /// Replaceable at run time (Settings may change it).
    public var policy: PresencePolicy
    /// Whether now is a quiet period. The app sets it from Settings (quiet
    /// hours) and, later, the calendar. Default: never quiet.
    public var isQuiet: @MainActor () -> Bool = { false }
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

        // Nothing is truly due: nothing to do. The coalescing window never starts
        // a pass by itself, or every heartbeat would pull an item in early.
        let dueNow = store.dueItems()
        guard !dueNow.isEmpty else {
            heldIDs.removeAll()
            return .idle
        }

        // Presence is judged for everything due now or within the window, so
        // holds are recorded for both (an item about to come due while the user
        // is away is held like any other).
        let window = store.settings.coalescingWindow
        let candidates = store.dueItems(within: window)
        let sample = idle.sample()
        var deferring = Set<Priority>()
        var uncounting = Set<Priority>()
        let quiet = isQuiet()
        for priority in Set(candidates.map(\.priority)) {
            var treatment = policy.treatment(for: priority, sample: sample)
            if quiet { treatment = QuietRule.treatment(for: priority, presence: treatment) }
            switch treatment {
            case .deliver: break
            case .deliverUncounted: uncounting.insert(priority)
            case .hold: deferring.insert(priority)
            }
        }

        // The window only applies when something due now will really be
        // delivered. If everything due now is held, nothing is pulled in early.
        let delivering = dueNow.contains { !deferring.contains($0.priority) }
        let lookahead = delivering ? window : 0
        let due = delivering ? candidates : dueNow
        let dueIDs = Set(due.map(\.id))

        let stillHeld = Set(candidates.filter { deferring.contains($0.priority) }.map(\.id))
        // Held earlier, due now, and no longer held: forgiven. Ids whose item was
        // answered, finished or dropped meanwhile aren't due, so they fall away
        // here and can never forgive a later nudge.
        let forgiving = heldIDs.intersection(dueIDs).subtracting(stillHeld)

        let nudges = store.processDueNudges(
            NudgeContext(
                deferring: deferring, uncounting: uncounting, forgiving: forgiving, lookahead: lookahead))
        heldIDs = stillHeld
        var plan = NudgeDelivery.plan(for: nudges)
        if quiet { plan.sound = nil }
        return NudgeRun(
            nudges: nudges,
            plan: plan,
            sample: sample,
            held: stillHeld,
            quiet: quiet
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

/// What a quiet period (quiet hours; later a busy calendar event) does to a
/// due nudge, on top of presence: an Alert waits and arrives once, when the
/// quiet period ends; an Urgent still arrives, without sound, and doesn't count
/// as ignored. Anything presence already holds stays held.
public enum QuietRule {
    public static func treatment(for priority: Priority, presence: PresenceTreatment) -> PresenceTreatment {
        if presence == .hold { return .hold }
        switch priority {
        case .normal: return presence
        case .alert: return .hold
        case .urgent: return .deliverUncounted
        }
    }
}
