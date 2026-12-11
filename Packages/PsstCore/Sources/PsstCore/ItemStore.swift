import Foundation
import Observation

public enum SnoozeError: Error, Equatable {
    /// Snoozing needs a time in the future. There is no "snooze for nothing".
    case timeNotInFuture
}

/// The app's single source of truth for items.
///
/// Every mutation is written to disk synchronously before the method returns.
/// If a write fails, the in-memory change is kept, `lastSaveError` is set, and
/// the next change retries. The data file is never touched on a failed write.
@MainActor
@Observable
public final class ItemStore {
    public private(set) var items: [PsstItem]
    public private(set) var lastCarryoverDay: Date?
    public private(set) var lastSaveError: Error?
    public let loadOutcome: LoadOutcome

    public var settings: NudgeSettings

    @ObservationIgnored private let storage: ItemStorage
    @ObservationIgnored private var saveObservers: [@MainActor (ItemDocument) -> Void] = []
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let calendar: Calendar

    public init(
        storage: ItemStorage,
        settings: NudgeSettings = NudgeSettings(),
        calendar: Calendar = .current,
        now: @escaping () -> Date = Date.init
    ) throws {
        let loaded = try storage.load()
        self.storage = storage
        self.settings = settings
        self.calendar = calendar
        self.now = now
        self.items = loaded.document.items
        self.lastCarryoverDay = loaded.document.lastCarryoverDay
        self.loadOutcome = loaded.outcome
    }

    // MARK: - Reading

    /// Active items that should be on screen now, most pressing first:
    /// priority (urgent first), then oldest first. The first is the focus item.
    public func visibleItems() -> [PsstItem] {
        let current = now()
        return items
            .filter { $0.isActive && !$0.isSnoozed(at: current) }
            .sorted {
                if $0.priority != $1.priority { return $0.priority > $1.priority }
                return $0.createdAt < $1.createdAt
            }
    }

    /// Active items hidden until a snooze or "Later" time, soonest first.
    public func snoozedItems() -> [PsstItem] {
        SnoozedList.items(from: items, now: now())
    }

    public func item(id: PsstItem.ID) -> PsstItem? {
        items.first { $0.id == id }
    }

    // MARK: - Capture and changes

    /// Captures a thought. Returns nil only if the text is empty or whitespace.
    /// The text is otherwise stored exactly as typed.
    @discardableResult
    public func add(title: String, priority: Priority = .normal) -> PsstItem? {
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        let item = PsstItem(title: title, priority: priority, createdAt: now())
        items.append(item)
        persist()
        return item
    }

    /// Calls `handler` with the saved document after every save that succeeds
    /// (never after a failed one). Runs inside the mutating call, so keep it
    /// short and don't change the store from it.
    public func observeSaves(_ handler: @escaping @MainActor (ItemDocument) -> Void) {
        saveObservers.append(handler)
    }

    /// Writes the current state to disk again, for after a failed save.
    public func retrySave() {
        persist()
    }

    public func complete(_ id: PsstItem.ID) {
        resolve(id, as: .done)
    }

    /// Drops an item. It stays in the data file with status `dropped`.
    public func drop(_ id: PsstItem.ID) {
        resolve(id, as: .dropped)
    }

    /// Brings a done or dropped item back, for undoing an accidental Done.
    public func reopen(_ id: PsstItem.ID) {
        let time = now()
        mutate(id) { item in
            guard item.status != .active else { return }
            item.status = .active
            item.resolvedAt = nil
            // Undo starts a fresh repeat clock: no nudge the instant it returns.
            NudgeScheduler.answer(&item)
            NudgeScheduler.startClock(&item, at: time)
        }
    }

    /// Undo after Done (or Drop): puts the item back exactly as it was just
    /// before, from the copy the caller kept. A snoozed item comes back snoozed
    /// with its original wake time, an escalated one stays escalated, and the
    /// repeat clock is the one it had. Only the status fields and nudge
    /// bookkeeping are restored; the text is the item's current text (nothing
    /// is lost if it changed meanwhile). An item that was overdue gets a fresh
    /// repeat clock rather than an instant nudge. Does nothing unless the item is
    /// currently done or dropped and `previous` was active.
    public func undoResolve(restoring previous: PsstItem) {
        guard previous.isActive,
              let index = items.firstIndex(where: { $0.id == previous.id }),
              !items[index].isActive else { return }
        var restored = previous
        restored.title = items[index].title
        // One exception to "exactly as it was": an item that was already overdue
        // (not snoozed) would nudge the instant it came back. Its repeat clock
        // restarts instead, as Undo always promised.
        let time = now()
        if restored.snoozedUntil == nil,
           let due = NudgeScheduler.nextDueDate(for: restored, settings: settings), due <= time {
            NudgeScheduler.startClock(&restored, at: time)
        }
        items[index] = restored
        persist()
    }

    /// Changes an item's text. Blank text is rejected and the original is kept.
    /// Returns true if the item now has the new text.
    @discardableResult
    public func rename(_ id: PsstItem.ID, to title: String) -> Bool {
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let index = items.firstIndex(where: { $0.id == id }) else {
            return false
        }
        guard items[index].title != title else { return true }
        items[index].title = title
        persist()
        return true
    }

    /// Changing priority is an answer (it clears the ignore count) and, when the
    /// new priority nudges, starts a fresh repeat clock.
    public func setPriority(_ id: PsstItem.ID, to priority: Priority) {
        let time = now()
        mutate(id) { item in
            guard item.priority != priority else { return }
            item.priority = priority
            item.escalatedAt = nil
            NudgeScheduler.answer(&item)
            if priority != .normal { NudgeScheduler.startClock(&item, at: time) }
        }
    }

    /// "Got it" on an Alert: quiets the nudge in view until the next repeat. It
    /// does NOT reset the ignore count, so an Alert that is "got it" every time
    /// is still promoted. Does nothing for Urgent items (no one-click dismiss),
    /// Normal items, or an item with no unanswered nudge.
    public func gotIt(_ id: PsstItem.ID) {
        guard let item = item(id: id), item.isActive, item.priority == .alert,
              item.awaitingAcknowledgement else { return }
        let time = now()
        mutate(id) { $0.gotItAt = time }
    }

    /// Hides the item until `time`, then nudges again. The time is required:
    /// snoozing must be a decision.
    public func snooze(_ id: PsstItem.ID, until time: Date) throws {
        guard time > now() else { throw SnoozeError.timeNotInFuture }
        mutate(id) { item in
            item.snoozedUntil = time
            NudgeScheduler.answer(&item)
        }
    }

    /// Ends a snooze now, from the snoozed list's "Wake now". It behaves exactly
    /// like a snooze ending on its own: the item is active and visible again and
    /// is due, so the next engine run nudges it once (and a Normal item just
    /// reappears). Does nothing for an item that isn't snoozed (never snoozed,
    /// already woken, done or dropped).
    public func wakeNow(_ id: PsstItem.ID) {
        let time = now()
        guard let item = item(id: id), item.isActive, item.isSnoozed(at: time) else { return }
        mutate(id) { $0.snoozedUntil = time }
    }

    // MARK: - Nudges

    /// When the app should next call `processDueNudges()`, or nil if nothing
    /// will ever be due.
    public func nextNudgeDate(context: NudgeContext = .none) -> Date? {
        NudgeScheduler.nextDueDate(for: items, settings: settings, context: context)
    }

    /// The store's notion of "now" (injected in tests).
    public func currentDate() -> Date { now() }

    /// Active items whose nudge is due now (or within `lookahead` seconds),
    /// whatever the user is doing. Read-only.
    public func dueItems(within lookahead: TimeInterval = 0) -> [PsstItem] {
        let current = now().addingTimeInterval(max(lookahead, 0))
        return items.filter {
            guard let due = NudgeScheduler.nextDueDate(for: $0, settings: settings) else { return false }
            return due <= current
        }
    }

    /// Repairs repeat clocks after the system clock went backwards (see
    /// `NudgeScheduler.repairClocks`) and saves if anything changed.
    public func repairClocks() {
        if NudgeScheduler.repairClocks(&items, now: now()) { persist() }
    }

    /// Records and returns every nudge that is due. Call from a timer, on wake,
    /// and on launch.
    @discardableResult
    public func processDueNudges(_ context: NudgeContext = .none) -> [Nudge] {
        let current = now()
        let repaired = NudgeScheduler.repairClocks(&items, now: current)
        let nudges = NudgeScheduler.process(&items, now: current, settings: settings, context: context)
        if repaired || !nudges.isEmpty { persist() }
        return nudges
    }

    // MARK: - Morning carryover

    /// Yesterday's (or older) unfinished items, if today's carryover hasn't been
    /// completed yet. Empty means there is nothing to show.
    ///
    /// Items snoozed into the future are left out. Items the user chose to Keep
    /// come back again the next morning, so a stale list can't build up quietly.
    public func pendingCarryover() -> [PsstItem] {
        let current = now()
        let today = calendar.startOfDay(for: current)
        guard lastCarryoverDay != today else { return [] }
        return items
            .filter { $0.isActive && $0.createdAt < today && !$0.isSnoozed(at: current) }
            .sorted { $0.createdAt < $1.createdAt }
    }

    /// "Later": hide the item until the chosen time.
    public func carryoverLater(_ id: PsstItem.ID, until time: Date) throws {
        try snooze(id, until: time)
    }

    /// Marks today's carryover as done, so it isn't shown again today.
    public func completeCarryover() {
        lastCarryoverDay = calendar.startOfDay(for: now())
        persist()
    }

    // MARK: - Internals

    private func resolve(_ id: PsstItem.ID, as status: PsstItem.Status) {
        let time = now()
        mutate(id) { item in
            item.status = status
            item.resolvedAt = time
            item.snoozedUntil = nil
            NudgeScheduler.answer(&item)
        }
    }

    private func mutate(_ id: PsstItem.ID, _ change: (inout PsstItem) -> Void) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        change(&items[index])
        persist()
    }

    private func persist() {
        let document = ItemDocument(items: items, lastCarryoverDay: lastCarryoverDay)
        do {
            try storage.save(document)
            lastSaveError = nil
            for observer in saveObservers { observer(document) }
        } catch {
            lastSaveError = error
        }
    }
}
