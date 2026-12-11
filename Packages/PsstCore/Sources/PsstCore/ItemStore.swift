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
            .filter { $0.isActive && !$0.isWaiting(at: current) }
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
    public func add(title: String, priority: Priority = .normal, dueAt: Date? = nil, repeatRule: RepeatRule? = nil) -> PsstItem? {
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        var item = PsstItem(title: title, priority: priority, createdAt: now())
        item.dueAt = dueAt
        item.repeatRule = repeatRule
        items.append(item)
        persist()
        return item
    }

    /// Captures text from outside the capture box (a psst:// link, Shortcuts,
    /// Apple Reminders), with the same rules: dates in the text are read (unless
    /// `readDates` is false) and taken out of the title, and a Normal item with
    /// a date becomes an Alert. `priority` nil means "not chosen" (Normal).
    /// `sourceID`, when given, makes the capture idempotent: if an item with it
    /// already exists, that item is returned and nothing is added.
    @discardableResult
    public func capture(
        _ text: String,
        priority: Priority? = nil,
        dueAt explicitDue: Date? = nil,
        readDates: Bool = true,
        sourceID: String? = nil
    ) -> PsstItem? {
        if let sourceID, let existing = items.first(where: { $0.sourceID == sourceID }) {
            // It may never have reached the disk: write again if the last save failed.
            if lastSaveError != nil { persist() }
            return existing
        }
        let parsed = readDates ? NaturalDate.parse(text, now: now(), calendar: calendar) : nil
        let due = explicitDue ?? parsed?.dueAt
        var chosen = priority ?? .normal
        if due != nil, priority == nil || priority == .normal { chosen = .alert }
        guard var item = add(
            title: parsed?.title ?? text,
            priority: chosen,
            dueAt: due,
            repeatRule: parsed?.repeatRule
        ) else { return nil }
        if let sourceID, let index = items.firstIndex(where: { $0.id == item.id }) {
            items[index].sourceID = sourceID
            item = items[index]
            persist()
        }
        return item
    }

    /// The item an outside caller means by "next": the focus item.
    public func nextItem() -> PsstItem? {
        visibleItems().first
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

    /// Marks an item done. A repeating item's next occurrence is added at the
    /// same time (returned, for the Undo bar's "next: …").
    @discardableResult
    public func complete(_ id: PsstItem.ID) -> PsstItem? {
        resolve(id, as: .done)
        return spawnNextOccurrence(of: id)
    }

    /// Drops an item. It stays in the data file with status `dropped`. For a
    /// repeating item this skips this time: the next occurrence still comes.
    @discardableResult
    public func drop(_ id: PsstItem.ID) -> PsstItem? {
        resolve(id, as: .dropped)
        return spawnNextOccurrence(of: id)
    }

    /// Sets, changes or stops (nil) an item's repeat. A rule that needs a
    /// weekday or a day of the month and has none takes them from the item's
    /// due time (or today). A repeating item with no due time gets the next
    /// occurrence as its due time, so it waits out of sight until then.
    public func setRepeat(_ id: PsstItem.ID, to rule: RepeatRule?) {
        let time = now()
        mutate(id) { item in
            guard var rule else {
                item.repeatRule = nil
                return
            }
            let anchor = item.dueAt ?? time
            if rule.kind == .weekly, rule.weekdays.isEmpty {
                rule = .weekly(on: [calendar.component(.weekday, from: anchor)])
            }
            item.repeatRule = rule
            if item.dueAt == nil {
                item.dueAt = rule.firstOccurrence(now: time, calendar: calendar)
            }
        }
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

    // MARK: - Start (M10)

    /// Start: a work block of `minutes`. The item's nudges pause until it ends,
    /// then Psst asks Done, More time or Stuck. Starting answers the current
    /// nudge. One item at a time: any other running block ends (without a
    /// check-in).
    public func start(_ id: PsstItem.ID, minutes: Int) {
        let time = now()
        guard let target = item(id: id), target.isActive else { return }
        for index in items.indices where items[index].id != id && items[index].focusUntil != nil {
            items[index].focusUntil = nil
        }
        mutate(id) { item in
            item.focusUntil = time.addingTimeInterval(TimeInterval(max(minutes, 1) * 60))
            NudgeScheduler.answer(&item)
        }
    }

    /// "More time": the block goes on for `minutes` more from now.
    public func moreTime(_ id: PsstItem.ID, minutes: Int) {
        let time = now()
        mutate(id) { item in
            guard item.focusUntil != nil else { return }
            item.focusUntil = time.addingTimeInterval(TimeInterval(max(minutes, 1) * 60))
            NudgeScheduler.answer(&item)
        }
    }

    /// "Stuck": the block ends and the card offers other ways forward (make it
    /// smaller, pick a real time, drop it, keep going). The repeat clock
    /// restarts, so it doesn't nudge straight away.
    public func stuck(_ id: PsstItem.ID) {
        let time = now()
        mutate(id) { item in
            item.focusUntil = nil
            item.deferrals = max(item.deferrals, PsstItem.rethinkThreshold)
            NudgeScheduler.answer(&item)
            NudgeScheduler.startClock(&item, at: time)
        }
    }

    /// Ends a block without an answer (the user changed their mind). The repeat
    /// clock restarts.
    public func stopFocus(_ id: PsstItem.ID) {
        let time = now()
        mutate(id) { item in
            guard item.focusUntil != nil else { return }
            item.focusUntil = nil
            NudgeScheduler.startClock(&item, at: time)
        }
    }

    /// Sets the optional first step. Blank clears it. Saying what the first step
    /// is counts as dealing with being stuck, so the rethink prompt goes.
    public func setFirstStep(_ id: PsstItem.ID, to text: String?) {
        let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        mutate(id) { item in
            item.firstStep = trimmed.isEmpty ? nil : trimmed
            if !trimmed.isEmpty { item.deferrals = 0 }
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
        withdrawSpawn(of: previous.id)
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
            item.focusUntil = nil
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
            item.deferrals += 1
            item.focusUntil = nil
            NudgeScheduler.answer(&item)
        }
    }

    /// "Pick a real time" from the rethink prompt: a snooze the user commits
    /// to, so the pushed-back count starts again.
    public func commit(_ id: PsstItem.ID, until time: Date) throws {
        guard time > now() else { throw SnoozeError.timeNotInFuture }
        mutate(id) { item in
            item.snoozedUntil = time
            item.deferrals = 0
            NudgeScheduler.answer(&item)
        }
    }

    /// "Keep going" on the rethink prompt: the item stays as it is and the
    /// prompt goes away until it has been pushed back a few more times.
    public func keepGoing(_ id: PsstItem.ID) {
        mutate(id) { $0.deferrals = 0 }
    }

    /// Ends a snooze now, from the snoozed list's "Wake now". It behaves exactly
    /// like a snooze ending on its own: the item is active and visible again and
    /// is due, so the next engine run nudges it once (and a Normal item just
    /// reappears). Does nothing for an item that isn't snoozed (never snoozed,
    /// already woken, done or dropped).
    public func wakeNow(_ id: PsstItem.ID) {
        let time = now()
        guard let item = item(id: id), item.isActive, item.isWaiting(at: time) else { return }
        mutate(id) { item in
            if item.isSnoozed(at: time) { item.snoozedUntil = time }
            if item.isScheduled(at: time) { item.dueAt = time }
        }
    }

    /// Sets or clears an item's due time. A future time hides it until then; a
    /// due time already past (or nil) leaves it on the list. The pending nudge is
    /// answered so the due time is a fresh start.
    public func setDue(_ id: PsstItem.ID, to date: Date?) {
        mutate(id) { item in
            item.dueAt = date
            NudgeScheduler.answer(&item)
        }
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

    /// Items handled in this morning's review (Keep, Drop or Later). Not
    /// saved: if Psst restarts mid-review, the rest is simply offered again.
    public private(set) var carryoverHandled: Set<PsstItem.ID> = []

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
            .filter { $0.isActive && $0.createdAt < today && !$0.isWaiting(at: current) }
            .sorted { $0.createdAt < $1.createdAt }
    }

    /// This morning's review, or nil when there is nothing to review.
    public func morningReview() -> MorningReview? {
        let remaining = pendingCarryover().filter { !carryoverHandled.contains($0.id) }
        guard !remaining.isEmpty else { return nil }
        return MorningReview(
            items: remaining,
            finishedYesterday: finishedYesterday().count
        )
    }

    /// Keep: the item stays as it is and is offered again tomorrow morning.
    public func carryoverKeep(_ id: PsstItem.ID) {
        guard carryoverItem(id) else { return }
        carryoverHandled.insert(id)
        mutate(id) { $0.deferrals += 1 }
        finishCarryoverIfDone()
    }

    /// Drop from the review. Returns the item as it was, for Undo.
    @discardableResult
    public func carryoverDrop(_ id: PsstItem.ID) -> PsstItem? {
        guard carryoverItem(id), let before = item(id: id) else { return nil }
        carryoverHandled.insert(id)
        drop(id)
        finishCarryoverIfDone()
        return before
    }

    /// "Later": hide the item until the chosen time.
    public func carryoverLater(_ id: PsstItem.ID, until time: Date) throws {
        try snooze(id, until: time)
        carryoverHandled.insert(id)
        finishCarryoverIfDone()
    }

    /// "Keep the rest": everything not yet handled is kept, and the review ends.
    public func keepRestOfCarryover() {
        let rest = pendingCarryover().filter { !carryoverHandled.contains($0.id) }
        for item in rest {
            if let index = items.firstIndex(where: { $0.id == item.id }) {
                items[index].deferrals += 1
            }
        }
        completeCarryover()
    }

    /// Fresh start: every unhandled item in the review except Urgent ones is
    /// moved to Later (until `time`) at once, and the review ends. Urgent items
    /// stay. Returns what is needed to undo it.
    public func freshStart(until time: Date) throws -> FreshStartUndo {
        guard time > now() else { throw SnoozeError.timeNotInFuture }
        let previousDay = lastCarryoverDay
        let previousHandled = carryoverHandled
        let targets = pendingCarryover().filter {
            !carryoverHandled.contains($0.id) && MorningReview.freshStartMoves($0)
        }
        var before: [PsstItem] = []
        for target in targets {
            guard let index = items.firstIndex(where: { $0.id == target.id }) else { continue }
            before.append(items[index])
            items[index].snoozedUntil = time
            items[index].deferrals += 1
            NudgeScheduler.answer(&items[index])
            carryoverHandled.insert(target.id)
        }
        // Urgent items stay in the review if any are left; otherwise it's done.
        if pendingCarryover().allSatisfy({ carryoverHandled.contains($0.id) }) {
            lastCarryoverDay = calendar.startOfDay(for: now())
        }
        persist()
        return FreshStartUndo(
            before: before,
            until: time,
            previousCarryoverDay: previousDay,
            previousHandled: previousHandled
        )
    }

    /// Undoes a fresh start: items still snoozed to that time come back as they
    /// were, and the review is offered again. Items changed since are left alone.
    public func undoFreshStart(_ undo: FreshStartUndo) {
        for before in undo.before {
            guard let index = items.firstIndex(where: { $0.id == before.id }),
                  items[index].isActive, items[index].snoozedUntil == undo.until else { continue }
            var restored = before
            restored.title = items[index].title
            items[index] = restored
        }
        lastCarryoverDay = undo.previousCarryoverDay
        carryoverHandled = undo.previousHandled
        persist()
    }

    /// Marks today's carryover as done, so it isn't shown again today.
    public func completeCarryover() {
        lastCarryoverDay = calendar.startOfDay(for: now())
        carryoverHandled = []
        persist()
    }

    private func carryoverItem(_ id: PsstItem.ID) -> Bool {
        pendingCarryover().contains { $0.id == id }
    }

    /// Ends the review once every item in it has an answer. (A dropped item
    /// is no longer pending, so it counts as answered.)
    private func finishCarryoverIfDone() {
        if pendingCarryover().allSatisfy({ carryoverHandled.contains($0.id) }) {
            completeCarryover()
        }
    }

    // MARK: - Done today

    /// Items finished (Done, not Dropped) since the start of today, most
    /// recent first.
    public func doneToday() -> [PsstItem] {
        let start = calendar.startOfDay(for: now())
        return items
            .filter { $0.status == .done && ($0.resolvedAt ?? .distantPast) >= start }
            .sorted { ($0.resolvedAt ?? .distantPast) > ($1.resolvedAt ?? .distantPast) }
    }

    /// Items finished yesterday, for the morning's "Yesterday you finished N".
    public func finishedYesterday() -> [PsstItem] {
        let today = calendar.startOfDay(for: now())
        guard let yesterday = calendar.date(byAdding: .day, value: -1, to: today) else { return [] }
        return items.filter {
            guard $0.status == .done, let resolved = $0.resolvedAt else { return false }
            return resolved >= yesterday && resolved < today
        }
    }

    // MARK: - Repeats

    /// After a repeating item is resolved: add its next occurrence, unless one
    /// is already open (so missed days never pile up).
    private func spawnNextOccurrence(of id: PsstItem.ID) -> PsstItem? {
        guard let finished = item(id: id), !finished.isActive, let rule = finished.repeatRule else { return nil }
        let time = now()
        // Only one open occurrence of a series, ever.
        if items.contains(where: { $0.isActive && $0.spawnedFrom == finished.id }) { return nil }

        let clock = finished.dueAt.map { calendar.dateComponents([.hour, .minute], from: $0) }
        let hour = clock?.hour ?? NaturalDate.defaultHour
        let minute = clock?.minute ?? 0
        let after = max(time, finished.dueAt ?? time)
        guard let due = rule.next(
            after: after, previousDue: finished.dueAt, doneAt: time,
            hour: hour, minute: minute, calendar: calendar
        ) else { return nil }

        // A promoted Alert goes back to Alert for the next time.
        let priority: Priority = finished.escalatedAt != nil ? .alert : finished.priority
        var next = PsstItem(title: finished.title, priority: priority, createdAt: time)
        next.dueAt = due
        next.repeatRule = rule
        next.spawnedFrom = finished.id
        next.firstStep = finished.firstStep
        items.append(next)
        persist()
        return next
    }

    /// Undo of a repeating item's Done or Drop: the occurrence it added is
    /// dropped (kept in the file, never deleted) if nobody has touched it.
    private func withdrawSpawn(of id: PsstItem.ID) {
        guard let index = items.firstIndex(where: { $0.isActive && $0.spawnedFrom == id }) else { return }
        items[index].status = .dropped
        items[index].resolvedAt = now()
    }

    // MARK: - Internals

    private func resolve(_ id: PsstItem.ID, as status: PsstItem.Status) {
        let time = now()
        mutate(id) { item in
            item.status = status
            item.resolvedAt = time
            item.snoozedUntil = nil
            item.focusUntil = nil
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
