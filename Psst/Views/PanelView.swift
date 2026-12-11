import AppKit
import OSLog
import SwiftUI
import PsstCore

private let log = PsstLog.panel
private let editLog = PsstLog.edit

/// The floating panel's content: one large focus item, the rest smaller below.
struct PanelView: View {
    let store: ItemStore
    let settings: SettingsStore
    /// Plays the small completion sound.
    let celebrate: @MainActor () -> Void

    var body: some View {
        // Re-evaluate periodically so snoozed items reappear when their time
        // comes, even if nothing else changed.
        TimelineView(.periodic(from: .now, by: 30)) { timeline in
            PanelContent(store: store, settings: settings, celebrate: celebrate, tick: timeline.date)
        }
        .frame(minWidth: 300, minHeight: 200)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

/// The most recent Done, Drop or Fresh start, kept for 10 seconds so it can be
/// undone. `before` is the item exactly as it was, so Undo restores it as it
/// was (snoozed items stay snoozed with their wake time).
enum PendingUndo: Equatable {
    /// `next` is a repeating item's next occurrence, if one was added.
    case resolved(before: PsstItem, verb: String, next: Date? = nil)
    case freshStart(FreshStartUndo)

    /// Restarts the 10-second timer whenever a new action replaces the old one.
    var key: String {
        switch self {
        case .resolved(let before, let verb, _): "\(verb)-\(before.id.uuidString)"
        case .freshStart(let undo): "fresh-\(undo.until.timeIntervalSince1970)-\(undo.count)"
        }
    }

    var text: String {
        switch self {
        case .resolved(let before, let verb, let next):
            guard let next else { return "\(verb): \(before.title)" }
            return "\(verb): \(before.title). Next: \(SnoozedList.wakeText(next, now: Date()))"
        case .freshStart(let undo):
            return undo.count == 1 ? "Moved 1 item to later" : "Moved \(undo.count) items to later"
        }
    }
}

private struct PanelContent: View {
    let store: ItemStore
    let settings: SettingsStore
    let celebrate: @MainActor () -> Void
    /// Only here so the view body re-runs on every timeline tick.
    let tick: Date

    /// "N more" under Up next was clicked.
    @State private var upNextExpanded = false
    /// The brief check mark after Done (the celebration).
    @State private var celebrating = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var pendingUndo: PendingUndo?
    /// The Done today list starts collapsed.
    @State private var doneTodayExpanded = false
    /// The snoozed list starts collapsed, and collapses again once it is empty.
    @State private var snoozedExpanded = false

    var body: some View {
        let review = store.morningReview()
        // A Normal item waiting in the morning review is shown there only, not
        // twice. Alert and Urgent items stay on the list: they nudge.
        let inReview = Set(review?.items.filter { $0.priority == .normal }.map(\.id) ?? [])
        let items = store.visibleItems().filter { !inReview.contains($0.id) }
        let snoozed = store.snoozedItems()

        VStack(spacing: 0) {
            if store.lastSaveError != nil {
                SaveErrorBanner()
            }

            let style = settings.settings.countdownStyle
            if style != .off,
               let countdown = Countdown.next(items: items, settings: store.settings, now: store.currentDate()) {
                CountdownIndicator(countdown: countdown, style: style)
            }

            if items.first != nil || review != nil {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if let review {
                            MorningReviewCard(
                                review: review,
                                now: store.currentDate(),
                                keep: { carryoverKeep($0) },
                                drop: { carryoverDrop($0) },
                                later: { item, time in carryoverLater(item, until: time) },
                                keepRest: { keepRest() },
                                freshStart: { freshStart(until: $0) }
                            )
                        }
                        if let focus = items.first {
                            FocusCard(
                                item: focus,
                                marks: marks(for: focus),
                                actions: actions(for: focus, from: "focus card"),
                                setRepeat: { setRepeat(focus, to: $0) },
                                start: startActions(for: focus)
                            )
                            // A new focus item must not inherit the old one's edit state.
                            .id(focus.id)

                            if focus.offersRethink {
                                RethinkCard(
                                    item: focus,
                                    commit: { commit(focus, until: $0) },
                                    drop: { dropFromRethink(focus) },
                                    keepGoing: { keepGoing(focus) },
                                    setFirstStep: { setFirstStep(focus, to: $0) }
                                )
                            }
                        }

                        let rest = Array(items.dropFirst())
                        if !rest.isEmpty {
                            let split = UpNext.split(rest, limit: settings.settings.upNextLimit, expanded: upNextExpanded)
                            Text("Up next")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .padding(.top, 4)
                            ForEach(split.shown) { item in
                                ItemRow(
                                    item: item,
                                    marks: marks(for: item),
                                    actions: actions(for: item, from: "row")
                                )
                            }
                            if split.hidden > 0 {
                                Button("\(split.hidden) more") { upNextExpanded = true }
                                    .buttonStyle(.link)
                                    .font(.caption)
                            } else if upNextExpanded, settings.settings.upNextLimit > 0, rest.count > settings.settings.upNextLimit {
                                Button("Show fewer") { upNextExpanded = false }
                                    .buttonStyle(.link)
                                    .font(.caption)
                            }
                        }
                    }
                    .padding(16)
                }
            } else {
                EmptyState()
            }

            if let pendingUndo {
                UndoBar(text: pendingUndo.text) {
                    undo(pendingUndo)
                }
                .task(id: pendingUndo.key) {
                    try? await Task.sleep(for: .seconds(10))
                    if !Task.isCancelled { self.pendingUndo = nil }
                }
            }

            let doneToday = store.doneToday()
            if !doneToday.isEmpty {
                DoneTodaySection(
                    items: doneToday,
                    expanded: $doneTodayExpanded,
                    notDone: { notDone($0) }
                )
            }

            if !snoozed.isEmpty {
                SnoozedSection(
                    items: snoozed,
                    now: store.currentDate(),
                    expanded: $snoozedExpanded,
                    actions: { actions(for: $0, from: "snoozed list") },
                    wakeNow: { wakeNow($0) }
                )
            }
        }
        .onChange(of: snoozed.isEmpty) { _, isEmpty in
            if isEmpty { snoozedExpanded = false }
        }
        .overlay {
            if celebrating {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 56))
                    .foregroundStyle(.green)
                    .transition(.scale.combined(with: .opacity))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .animation(.spring(duration: 0.35), value: celebrating)
        // Clicking blank space ends any edit in progress (which saves it).
        // Titles and buttons handle their own clicks first.
        .contentShape(Rectangle())
        .onTapGesture {
            guard EditFocus.isEditing else { return }
            // The tail of the double-click that opened the edit can land here
            // before the field exists. That is not the user clicking away.
            guard EditFocus.blankClickOutcome(for: NSApp.currentEvent) == .endEdit else {
                editLog.notice("blank click ignored: part of opening the edit")
                return
            }
            EditFocus.endDeliberately(reason: "blank click") {
                NSApp.floatingPanel?.makeFirstResponder(nil)
            }
        }
    }

    private func marks(for item: PsstItem) -> ItemMarks {
        ItemMarks(cues: NudgeCues(item: item, settings: store.settings, now: store.currentDate()))
    }

    private func actions(for item: PsstItem, from source: String) -> ItemActions {
        ItemActions(
            done: { complete(item, from: source) },
            rename: { store.rename(item.id, to: $0) },
            gotIt: { gotIt(item) },
            snoozeKind: { snooze(item, kind: $0) },
            snoozeAt: { snooze(item, until: $0) },
            snoozeOptions: SnoozeChoices.options(now: store.currentDate())
        )
    }

    /// Ends a snooze now. The item is due again, so the next engine run (the
    /// coordinator re-arms on this save) nudges it.
    private func wakeNow(_ item: PsstItem) {
        log.notice("wake now item=\(item.id.uuidString, privacy: .public) priority=\(item.priority.rawValue, privacy: .public)")
        store.wakeNow(item.id)
    }

    /// Quiets the nudge in view (Alert only). Doesn't reset the ignore count.
    private func gotIt(_ item: PsstItem) {
        log.notice("Got it pressed item=\(item.id.uuidString, privacy: .public)")
        store.gotIt(item.id)
    }

    /// One of the menu's fixed times. The time is worked out now, when the user
    /// chooses, not when the menu was drawn, so a menu left open can't snooze to
    /// a moment that has already passed.
    private func snooze(_ item: PsstItem, kind: SnoozeOption.Kind) {
        guard let option = SnoozeChoices.options(now: store.currentDate()).first(where: { $0.kind == kind }) else {
            log.notice("snooze option no longer offered item=\(item.id.uuidString, privacy: .public)")
            return
        }
        _ = snooze(item, until: option.date)
    }

    /// Returns false (and snoozes nothing) if the time isn't in the future.
    @discardableResult
    private func snooze(_ item: PsstItem, until time: Date) -> Bool {
        do {
            try store.snooze(item.id, until: time)
            let minutes = Int(time.timeIntervalSince(store.currentDate()) / 60)
            log.notice("snoozed item=\(item.id.uuidString, privacy: .public) priority=\(item.priority.rawValue, privacy: .public) in~\(minutes)min")
            return true
        } catch {
            log.notice("snooze refused item=\(item.id.uuidString, privacy: .public): time not in the future")
            return false
        }
    }

    // MARK: Undo, morning review, Done today, rethink

    private func undo(_ action: PendingUndo) {
        switch action {
        case .resolved(let before, let verb, _):
            log.notice("undo \(verb, privacy: .public) item=\(before.id.uuidString, privacy: .public)")
            store.undoResolve(restoring: before)
        case .freshStart(let undo):
            log.notice("undo fresh start: \(undo.count) item(s)")
            store.undoFreshStart(undo)
        }
        pendingUndo = nil
    }

    private func carryoverKeep(_ item: PsstItem) {
        log.notice("morning: keep item=\(item.id.uuidString, privacy: .public)")
        withAnimation(.easeInOut(duration: 0.2)) { store.carryoverKeep(item.id) }
    }

    private func carryoverDrop(_ item: PsstItem) {
        log.notice("morning: drop item=\(item.id.uuidString, privacy: .public)")
        withAnimation(.easeInOut(duration: 0.2)) {
            if let before = store.carryoverDrop(item.id) {
                pendingUndo = .resolved(before: before, verb: "Dropped")
            }
        }
    }

    @discardableResult
    private func carryoverLater(_ item: PsstItem, until time: Date) -> Bool {
        do {
            try store.carryoverLater(item.id, until: time)
            log.notice("morning: later item=\(item.id.uuidString, privacy: .public)")
            return true
        } catch {
            return false
        }
    }

    private func keepRest() {
        log.notice("morning: keep the rest")
        withAnimation(.easeInOut(duration: 0.2)) { store.keepRestOfCarryover() }
    }

    @discardableResult
    private func freshStart(until time: Date) -> Bool {
        do {
            let undo = try store.freshStart(until: time)
            log.notice("morning: fresh start moved \(undo.count) item(s)")
            pendingUndo = .freshStart(undo)
            return true
        } catch {
            return false
        }
    }

    private func notDone(_ item: PsstItem) {
        log.notice("done today: not done item=\(item.id.uuidString, privacy: .public)")
        store.reopen(item.id)
    }

    @discardableResult
    private func commit(_ item: PsstItem, until time: Date) -> Bool {
        do {
            try store.commit(item.id, until: time)
            log.notice("rethink: real time item=\(item.id.uuidString, privacy: .public)")
            return true
        } catch {
            return false
        }
    }

    private func dropFromRethink(_ item: PsstItem) {
        log.notice("rethink: drop item=\(item.id.uuidString, privacy: .public)")
        let before = store.item(id: item.id) ?? item
        withAnimation(.easeInOut(duration: 0.2)) {
            let next = store.drop(item.id)
            pendingUndo = .resolved(before: before, verb: "Dropped", next: next?.dueAt)
        }
    }

    private func setRepeat(_ item: PsstItem, to rule: RepeatRule?) {
        log.notice("repeat set item=\(item.id.uuidString, privacy: .public) rule=\(rule?.kind.rawValue ?? "none", privacy: .public)")
        store.setRepeat(item.id, to: rule)
    }

    private func startActions(for item: PsstItem) -> StartActions {
        let minutes = settings.settings.focusMinutes
        return StartActions(
            minutes: minutes,
            start: {
                log.notice("start item=\(item.id.uuidString, privacy: .public) minutes=\(minutes)")
                store.start(item.id, minutes: minutes)
            },
            moreTime: { extra in
                log.notice("more time item=\(item.id.uuidString, privacy: .public) minutes=\(extra)")
                store.moreTime(item.id, minutes: extra)
            },
            stuck: {
                log.notice("stuck item=\(item.id.uuidString, privacy: .public)")
                store.stuck(item.id)
            },
            stop: {
                log.notice("start stopped item=\(item.id.uuidString, privacy: .public)")
                store.stopFocus(item.id)
            },
            setFirstStep: { setFirstStep(item, to: $0) }
        )
    }

    private func setFirstStep(_ item: PsstItem, to text: String?) {
        log.notice("first step set item=\(item.id.uuidString, privacy: .public) chars=\(text?.count ?? 0)")
        store.setFirstStep(item.id, to: text)
    }

    private func keepGoing(_ item: PsstItem) {
        log.notice("rethink: keep going item=\(item.id.uuidString, privacy: .public)")
        store.keepGoing(item.id)
    }

    private func complete(_ item: PsstItem, from source: String) {
        // Diagnostic: records which control fired and the event behind it, so an
        // unexpected completion can be traced. Never logs the item's text.
        let event = NSApp.currentEvent
        log.notice("""
            Done pressed from \(source, privacy: .public); \
            event=\(event.map { "\($0.type.rawValue)" } ?? "none", privacy: .public) \
            at=\(event.map { "\(Int($0.locationInWindow.x)),\(Int($0.locationInWindow.y))" } ?? "-", privacy: .public) \
            item=\(item.id.uuidString, privacy: .public)
            """)
        withAnimation(.easeInOut(duration: 0.2)) {
            let before = store.item(id: item.id) ?? item
            let next = store.complete(item.id)
            pendingUndo = .resolved(before: before, verb: "Done", next: next?.dueAt)
        }
        // The small celebration: a soft sound and a brief check mark. No
        // points, no streaks. Off in Settings; Reduce Motion skips the motion.
        if settings.settings.celebration {
            celebrate()
            if !reduceMotion {
                celebrating = true
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(900))
                    celebrating = false
                }
            }
        }
    }
}

// MARK: - Cards and rows

/// What an item's card shows about its nudges: the pure cues from PsstCore.
private struct ItemMarks {
    var cues: NudgeCues

    var awaiting: Bool { cues.awaiting }
    var escalated: Bool { cues.escalated }
    var promoted: Bool { cues.promoted }
}

/// What the buttons on a card do.
struct ItemActions {
    let done: () -> Void
    let rename: (String) -> Bool
    let gotIt: () -> Void
    let snoozeKind: (SnoozeOption.Kind) -> Void
    /// Returns false if the time was refused (not in the future).
    let snoozeAt: (Date) -> Bool
    /// The menu entries as of now (labels only; the time is recomputed on choice).
    let snoozeOptions: [SnoozeOption]
}

private struct FocusCard: View {
    let item: PsstItem
    let marks: ItemMarks
    let actions: ItemActions
    let setRepeat: (RepeatRule?) -> Void
    let start: StartActions

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if item.priority != .normal {
                HStack(spacing: 6) {
                    Text(item.priority.label.uppercased())
                        .font(.caption.weight(.bold))
                        .foregroundStyle(item.priority.labelColor)
                    if marks.promoted {
                        Text("promoted from Alert")
                            .font(.caption)
                            .foregroundStyle(item.priority.labelColor)
                    }
                    Spacer(minLength: 0)
                    if marks.awaiting {
                        Label("Waiting for you", systemImage: "bell.fill")
                            .font(.caption)
                            .foregroundStyle(item.priority.labelColor)
                    }
                }
            }
            // With a first step, the step is what to do next, so it is the
            // big line and the item's text is the smaller one.
            if let step = item.firstStep {
                VStack(alignment: .leading, spacing: 2) {
                    Text("First step")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(step)
                        .font(.title2.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                }
                EditableTitle(title: item.title, style: .row, lineLimit: nil, onCommit: actions.rename)
            } else {
                EditableTitle(title: item.title, style: .focus, lineLimit: nil, onCommit: actions.rename)
            }
            HStack(spacing: 10) {
                if let due = item.dueAt {
                    Label("Due \(SnoozedList.wakeText(due, now: Date()))", systemImage: "calendar")
                }
                if let rule = item.repeatRule {
                    Label(rule.text, systemImage: "arrow.triangle.2.circlepath")
                }
                Spacer(minLength: 0)
                FirstStepButton(current: item.firstStep, title: item.title, save: start.setFirstStep)
                RepeatMenu(item: item, setRepeat: setRepeat)
            }
            .font(.caption)
            .foregroundStyle(.secondary)

            if marks.cues.checkIn {
                CheckInRow(item: item, done: actions.done, start: start)
            } else {
            HStack(spacing: 10) {
                Button("Done", action: actions.done)
                    .controlSize(.large)
                    .buttonStyle(.borderedProminent)
                    .tint(item.priority == .normal ? .accentColor : item.priority.tint)
                // Alert only, and only while there is a nudge to quiet. Urgent has
                // no dismiss: just Done or Snooze.
                if marks.cues.offersGotIt {
                    Button("Got it", action: actions.gotIt)
                        .controlSize(.large)
                        .help("Quiet this nudge. It will nudge again at the next repeat.")
                }
                if marks.cues.offersStart {
                    Button("Start", action: start.start)
                        .controlSize(.large)
                        .help("Work on it now. Nudges for it pause for \(start.minutes) minutes, then Psst checks in.")
                }
                if marks.cues.focusing, let until = item.focusUntil {
                    FocusTimeLeft(until: until, stop: start.stop)
                }
                if marks.cues.offersSnooze {
                    SnoozeButton(actions: actions, title: item.title)
                }
            }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(item.priority.wash, in: RoundedRectangle(cornerRadius: 12))
        .nudgeEmphasis(tint: item.priority.tint, marks: marks, cornerRadius: 12)
        .accessibilityElement(children: .contain)
    }
}

private struct ItemRow: View {
    let item: PsstItem
    let marks: ItemMarks
    let actions: ItemActions

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Button(action: actions.done) {
                Image(systemName: "circle")
                    .foregroundStyle(item.priority.tint)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Done: \(item.title)")

            EditableTitle(title: item.title, style: .row, lineLimit: 3, onCommit: actions.rename)

            if item.priority != .normal {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(marks.promoted ? "Urgent (promoted)" : item.priority.label)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(item.priority.labelColor)
                    if marks.awaiting {
                        Image(systemName: "bell.fill")
                            .font(.caption2)
                            .foregroundStyle(item.priority.labelColor)
                            .accessibilityLabel("Waiting for you")
                    }
                }
                if marks.cues.offersSnooze {
                    SnoozeRowMenu(item: item, marks: marks, actions: actions)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(item.priority.wash, in: RoundedRectangle(cornerRadius: 8))
        .nudgeEmphasis(tint: item.priority.tint, marks: marks, cornerRadius: 8)
    }
}

// MARK: - Snooze

/// The menu's fixed times plus "Pick a time…". Every entry has equal weight and
/// none is highlighted or chosen for the user: snoozing is a decision.
struct SnoozeMenuItems: View {
    let actions: ItemActions
    let onPickATime: () -> Void

    var body: some View {
        ForEach(actions.snoozeOptions) { option in
            Button(option.label) { actions.snoozeKind(option.kind) }
        }
        Divider()
        Button("Pick a time…", action: onPickATime)
    }
}

/// "Snooze…" on a card. Opens the menu; "Pick a time…" opens the date picker.
struct SnoozeButton: View {
    let actions: ItemActions
    let title: String
    var size: ControlSize = .large
    var label: String = "Snooze…"
    @State private var showPicker = false

    var body: some View {
        Menu(label) {
            SnoozeMenuItems(actions: actions) { showPicker = true }
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .controlSize(size)
        .fixedSize()
        .accessibilityLabel("\(label) \(title)")
        .popover(isPresented: $showPicker, arrowEdge: .bottom) {
            SnoozePickerPopover(actions: actions) { showPicker = false }
        }
    }
}

/// The "…" menu on a smaller row: Got it (Alert) and Snooze…, so a nudge on an
/// item that isn't the focus can be answered without reordering anything.
private struct SnoozeRowMenu: View {
    let item: PsstItem
    let marks: ItemMarks
    let actions: ItemActions
    @State private var showPicker = false

    var body: some View {
        Menu {
            if marks.cues.offersGotIt {
                Button("Got it", action: actions.gotIt)
            }
            Menu("Snooze…") {
                SnoozeMenuItems(actions: actions) { showPicker = true }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("More actions: \(item.title)")
        .popover(isPresented: $showPicker, arrowEdge: .bottom) {
            SnoozePickerPopover(actions: actions) { showPicker = false }
        }
    }
}

/// Gives the window it is in the keyboard as soon as it appears. For the date
/// picker's popover: clicking "Snooze…" no longer makes the panel key, so the
/// picker has to ask for focus itself.
struct KeyboardClaim: NSViewRepresentable {
    func makeNSView(context: Context) -> ClaimingView { ClaimingView() }
    func updateNSView(_ view: ClaimingView, context: Context) {}

    final class ClaimingView: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else { return }
            // After the popover has finished coming on screen.
            DispatchQueue.main.async { [weak self] in
                guard let window = self?.window else { return }
                NSApp.activate()
                window.makeKey()
                PsstLog.panel.notice("date picker asked for key: isKey=\(window.isKeyWindow, privacy: .public) appActive=\(NSApp.isActive, privacy: .public)")
            }
        }
    }
}

/// "Pick a time…": a calendar and clock. Snooze stays disabled until the time is
/// in the future. Its popover takes the keyboard while open (`KeyboardClaim`).
struct SnoozePickerPopover: View {
    let actions: ItemActions
    let close: () -> Void

    @State private var picked: Date

    init(actions: ItemActions, close: @escaping () -> Void) {
        self.actions = actions
        self.close = close
        // A starting point for the controls, not a choice: nothing happens
        // until the user presses Snooze.
        _picked = State(initialValue: SnoozeChoices.pickerStart(now: Date()))
    }

    var body: some View {
        // What is shown beside the button and what is stored: one value.
        let chosen = SnoozeChoices.pickedTime(picked)
        return VStack(alignment: .leading, spacing: 12) {
            Text("Snooze until")
                .font(.headline)
            // No `in:` range on purpose. A lower limit of "now" moved each time
            // the view was rebuilt, and the picker then changed its own value:
            // to that instant, or on screen only. Past times are refused by
            // disabling Snooze instead.
            DatePicker(
                "Snooze until",
                selection: $picked,
                displayedComponents: [.date, .hourAndMinute]
            )
            .datePickerStyle(.graphical)
            .labelsHidden()
            HStack(spacing: 10) {
                Button("Cancel", action: close)
                Spacer(minLength: 0)
                // The chosen moment in words, so a stray click on the calendar
                // shows before it is confirmed.
                Text(SnoozedList.fullText(chosen, now: Date()))
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .accessibilityLabel("Snooze until \(SnoozedList.fullText(chosen, now: Date()))")
                Button("Snooze") {
                    if actions.snoozeAt(chosen) { close() }
                }
                .buttonStyle(.borderedProminent)
                .disabled(!SnoozeChoices.isValidPickedTime(picked, now: Date()))
            }
        }
        .padding(16)
        .frame(width: 340)
        .background(KeyboardClaim())
    }
}

// MARK: - Snoozed list

/// The "N snoozed" line as a disclosure, collapsed by default. Expanded, it lists
/// each snoozed item (soonest first) with Wake now, Done and Snooze….
private struct SnoozedSection: View {
    let items: [PsstItem]
    let now: Date
    @Binding var expanded: Bool
    let actions: (PsstItem) -> ItemActions
    let wakeNow: (PsstItem) -> Void

    private static let listHeight: CGFloat = 220

    /// "3 snoozed", or "3 later" once any of them is waiting for a due time.
    private var headline: String {
        items.allSatisfy({ $0.isSnoozed(at: now) }) ? "\(items.count) snoozed" : "\(items.count) later"
    }

    var body: some View {
        VStack(spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) { expanded.toggle() }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                    Text(headline)
                        .font(.caption)
                }
                .foregroundStyle(.secondary)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(headline)
            .accessibilityValue(expanded ? "expanded" : "collapsed")
            .accessibilityHint("Shows or hides the snoozed items")

            if expanded {
                // A short list sits at its natural height; a long one scrolls.
                ViewThatFits(in: .vertical) {
                    list
                    ScrollView { list }
                }
                .frame(maxHeight: Self.listHeight)
            }
        }
    }

    private var list: some View {
        VStack(spacing: 6) {
            ForEach(items) { item in
                SnoozedRow(item: item, now: now, actions: actions(item), wakeNow: { wakeNow(item) })
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
    }
}

private struct SnoozedRow: View {
    let item: PsstItem
    let now: Date
    let actions: ItemActions
    let wakeNow: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Circle()
                    .fill(item.priority.tint)
                    .frame(width: 8, height: 8)
                    .accessibilityLabel(item.priority.label)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(.callout)
                        .lineLimit(2)
                    if let wake = item.returnsAt(now: now) {
                        Text("\(item.isSnoozed(at: now) ? "Wakes" : "Due") \(SnoozedList.wakeText(wake, now: now))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 8) {
                Button("Wake now", action: wakeNow)
                    .help("End the snooze now. It will nudge again straight away.")
                Button("Done", action: actions.done)
                SnoozeButton(actions: actions, title: item.title, size: .small)
            }
            .controlSize(.small)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(item.priority.wash, in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .contain)
    }
}

// MARK: - Nudge cues

private extension View {
    /// The border that says "a nudge is waiting for you". It draws exactly what
    /// `NudgeCues.pulse` says: nothing, a slow pulse, or the escalated pulse.
    func nudgeEmphasis(tint: Color, marks: ItemMarks, cornerRadius: CGFloat) -> some View {
        overlay {
            if marks.cues.pulse != .none {
                PulseBorder(pulse: marks.cues.pulse, tint: tint, cornerRadius: cornerRadius)
                    // A change between the two kinds starts a fresh animation.
                    .id(marks.cues.pulse)
                    .allowsHitTesting(false)
            }
        }
    }
}

/// A pulsing border. Waiting: slow, in the priority's colour. Escalated:
/// faster, thicker and always red. With Reduce Motion on nothing moves: the
/// border is steady (and for escalated, thick and red).
private struct PulseBorder: View {
    let pulse: NudgeCues.Pulse
    let tint: Color
    let cornerRadius: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var bright = false

    private var escalated: Bool { pulse == .escalatedPulse }
    private var colour: Color { escalated ? .red : tint }
    private var width: CGFloat { escalated ? 4 : (reduceMotion ? 2.5 : 2) }
    /// Seconds from dim to bright.
    private var halfPeriod: Double { escalated ? 0.45 : 1.3 }

    private var opacity: Double {
        if reduceMotion { return 1 }
        return bright ? 1 : (escalated ? 0.2 : 0.3)
    }

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius)
            .strokeBorder(colour, lineWidth: width)
            .opacity(opacity)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: halfPeriod).repeatForever(autoreverses: true)) {
                    bright = true
                }
            }
    }
}

/// The two sizes of item text, as SwiftUI and AppKit fonts that match.
private enum TitleStyle {
    case focus
    case row

    var font: Font {
        switch self {
        case .focus: .title2.weight(.semibold)
        case .row: .body
        }
    }

    var nsFont: NSFont {
        switch self {
        case .focus:
            NSFont.systemFont(ofSize: NSFont.preferredFont(forTextStyle: .title2).pointSize, weight: .semibold)
        case .row:
            NSFont.preferredFont(forTextStyle: .body)
        }
    }
}

/// An item's text. Click to edit; Return or clicking away saves; Esc cancels.
/// A blank edit is rejected by the store and the original text stays.
private struct EditableTitle: View {
    let title: String
    let style: TitleStyle
    let lineLimit: Int?
    /// Returns false if the new text was rejected.
    let onCommit: (String) -> Bool

    @State private var isEditing = false
    /// True from the first click until the field is showing (or we give up).
    /// A quick second click must not start a second edit.
    @State private var isStarting = false
    @State private var draft = ""

    var body: some View {
        Group {
            if isEditing {
                InlineTextEditor(
                    text: $draft,
                    font: style.nsFont,
                    onReturn: { commit(reason: "return", restoreFocus: true) },
                    onEscape: { cancel(reason: "escape", restoreFocus: true) },
                    onFocusLost: { commit(reason: "focus lost", restoreFocus: false) }
                )
                // If the view goes away mid-edit (the list reordered), the
                // draft is saved rather than lost.
                .onDisappear { commit(reason: "view removed", restoreFocus: false) }
                // Clicking into another app takes key status from the panel.
                // The draft is saved; the user's choice of app is left alone.
                .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { note in
                    if note.object is FloatingPanel { commit(reason: "panel lost key", restoreFocus: false) }
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 2)
                .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                .padding(.horizontal, -4)
                .padding(.vertical, -2)
            } else {
                Text(title)
                    .font(style.font)
                    .lineLimit(lineLimit)
                    .fixedSize(horizontal: false, vertical: lineLimit == nil)
                    // The whole line is the click target, not just the glyphs.
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    // Starts on mouse-down, not on release, so the edit is there
                    // before the second click of a quick double-click arrives.
                    .gesture(DragGesture(minimumDistance: 0).onChanged { _ in startEdit() })
                    .help("Click to edit")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Opens the editor. Called as soon as the mouse goes down on the text.
    private func startEdit() {
        let event = NSApp.currentEvent
        let clicks = event?.clickCount ?? 0
        let wasActive = EditFocus.gestureStartedWhileActive
        let panelKey = NSApp.floatingPanel?.isKeyWindow ?? false
        // Dragging calls this repeatedly; only the press itself is worth logging.
        if event?.type == .leftMouseDown {
            editLog.notice("edit attempt: clicks=\(clicks) startedActive=\(wasActive, privacy: .public) panelKey=\(panelKey, privacy: .public) editing=\(isEditing, privacy: .public) starting=\(isStarting, privacy: .public)")
        }
        // The first click of a quick double-click starts the edit;
        // the second must not start another.
        guard !isEditing, !isStarting else { return }

        // Psst already holds the keyboard: open the field at once.
        if EditFocus.beginIfReady() {
            draft = title
            isEditing = true
            editLog.notice("edit started immediately (startedActive=\(wasActive, privacy: .public))")
            return
        }

        // Otherwise show the field only once Psst really holds the keyboard.
        // Typing would otherwise go to whatever app is behind the panel. If
        // focus can't be had, don't start, and don't move the user's focus
        // anywhere either.
        isStarting = true
        Task { @MainActor in
            defer { isStarting = false }
            let began = Date()
            guard await EditFocus.begin() else {
                editLog.notice("edit not started: could not get keyboard focus (startedActive=\(wasActive, privacy: .public))")
                return
            }
            draft = title
            isEditing = true
            let ms = Int(Date().timeIntervalSince(began) * 1000)
            editLog.notice("edit started after \(ms)ms (startedActive=\(wasActive, privacy: .public))")
        }
    }

    private func commit(reason: String, restoreFocus: Bool) {
        guard isEditing else { return }
        isEditing = false
        let saved = onCommit(draft)
        let (why, restore) = EditFocus.resolve(reason: reason, restoreFocus: restoreFocus)
        EditFocus.finish(reason: "\(why), saved=\(saved)", restoreFocus: restore)
    }

    private func cancel(reason: String, restoreFocus: Bool) {
        guard isEditing else { return }
        isEditing = false
        let (why, restore) = EditFocus.resolve(reason: reason, restoreFocus: restoreFocus)
        EditFocus.finish(reason: why, restoreFocus: restore)
    }
}

// MARK: - Supporting views

private struct UndoBar: View {
    let text: String
    let onUndo: () -> Void

    var body: some View {
        HStack {
            Text(text)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer()
            Button("Undo", action: onUndo)
        }
        .font(.callout)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color.primary.opacity(0.08))
    }
}

private struct EmptyState: View {
    var body: some View {
        VStack(spacing: 6) {
            Spacer()
            Image(systemName: "checkmark.circle")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text("Nothing on your plate")
                .font(.headline)
            Text("Anything you capture will show up here.")
                .font(.callout)
                .foregroundStyle(.secondary)
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .padding()
    }
}

private struct SaveErrorBanner: View {
    var body: some View {
        Label("Couldn't save to disk. Psst will keep retrying.", systemImage: "exclamationmark.triangle.fill")
            .font(.callout)
            .padding(8)
            .frame(maxWidth: .infinity)
            .background(Color.yellow.opacity(0.3))
    }
}
