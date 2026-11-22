import AppKit
import OSLog
import SwiftUI
import PsstCore

private let log = PsstLog.panel
private let editLog = PsstLog.edit

/// The floating panel's content: one large focus item, the rest smaller below.
struct PanelView: View {
    let store: ItemStore
    let highlights: NudgeHighlights

    var body: some View {
        // Re-evaluate periodically so snoozed items reappear when their time
        // comes, even if nothing else changed.
        TimelineView(.periodic(from: .now, by: 30)) { timeline in
            PanelContent(store: store, highlights: highlights, tick: timeline.date)
        }
        .frame(minWidth: 300, minHeight: 200)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

/// The most recent Done, kept briefly so it can be undone.
private struct RecentlyDone: Equatable {
    let id: PsstItem.ID
    let title: String
}

private struct PanelContent: View {
    let store: ItemStore
    let highlights: NudgeHighlights
    /// Only here so the view body re-runs on every timeline tick.
    let tick: Date

    @State private var recentlyDone: RecentlyDone?

    var body: some View {
        let items = store.visibleItems()
        let snoozedCount = store.snoozedItems().count

        VStack(spacing: 0) {
            if store.lastSaveError != nil {
                SaveErrorBanner()
            }

            if let focus = items.first {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        FocusCard(
                            item: focus,
                            marks: marks(for: focus),
                            actions: actions(for: focus, from: "focus card")
                        )
                        // A new focus item must not inherit the old one's edit state.
                        .id(focus.id)

                        let rest = items.dropFirst()
                        if !rest.isEmpty {
                            Text("Up next")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .padding(.top, 4)
                            ForEach(rest) { item in
                                ItemRow(
                                    item: item,
                                    marks: marks(for: item),
                                    actions: actions(for: item, from: "row")
                                )
                            }
                        }
                    }
                    .padding(16)
                }
            } else {
                EmptyState()
            }

            if let recentlyDone {
                UndoBar(title: recentlyDone.title) {
                    store.reopen(recentlyDone.id)
                    self.recentlyDone = nil
                }
                .task(id: recentlyDone.id) {
                    try? await Task.sleep(for: .seconds(10))
                    if !Task.isCancelled { self.recentlyDone = nil }
                }
            }

            if snoozedCount > 0 {
                Text("\(snoozedCount) snoozed")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity)
            }
        }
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
        ItemMarks(
            cues: NudgeCues(item: item, settings: store.settings),
            flashing: highlights.flashing.contains(item.id)
        )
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
            store.complete(item.id)
            recentlyDone = RecentlyDone(id: item.id, title: item.title)
        }
    }
}

// MARK: - Cards and rows

/// What an item's card shows about its nudges: the pure cues from PsstCore,
/// plus whether it just nudged (the short flash).
private struct ItemMarks {
    var cues: NudgeCues
    var flashing: Bool

    var awaiting: Bool { cues.awaiting }
    var escalated: Bool { cues.escalated }
    var promoted: Bool { cues.promoted }
}

/// What the buttons on a card do.
private struct ItemActions {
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
            EditableTitle(title: item.title, style: .focus, lineLimit: nil, onCommit: actions.rename)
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
                if marks.cues.offersSnooze {
                    SnoozeButton(actions: actions, title: item.title)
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
private struct SnoozeMenuItems: View {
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
private struct SnoozeButton: View {
    let actions: ItemActions
    let title: String
    @State private var showPicker = false

    var body: some View {
        Menu("Snooze…") {
            SnoozeMenuItems(actions: actions) { showPicker = true }
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .controlSize(.large)
        .fixedSize()
        .accessibilityLabel("Snooze: \(title)")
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

/// "Pick a time…": a calendar and clock. Snooze stays disabled until the time is
/// in the future. Mouse-driven on purpose, so it works without Psst taking the
/// keyboard.
private struct SnoozePickerPopover: View {
    let actions: ItemActions
    let close: () -> Void

    @State private var picked: Date
    private let earliest: Date

    init(actions: ItemActions, close: @escaping () -> Void) {
        self.actions = actions
        self.close = close
        let now = Date()
        earliest = now
        // A starting point for the controls, not a choice: nothing happens
        // until the user presses Snooze.
        let start = now.addingTimeInterval(60 * 60)
        _picked = State(initialValue: Calendar.current.date(
            bySetting: .second, value: 0, of: start) ?? start)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Snooze until")
                .font(.headline)
            DatePicker(
                "Snooze until",
                selection: $picked,
                in: earliest...,
                displayedComponents: [.date, .hourAndMinute]
            )
            .datePickerStyle(.graphical)
            .labelsHidden()
            HStack {
                Button("Cancel", action: close)
                Spacer()
                Button("Snooze") {
                    if actions.snoozeAt(picked) { close() }
                }
                .buttonStyle(.borderedProminent)
                .disabled(!SnoozeChoices.isValidPickedTime(picked, now: Date()))
            }
        }
        .padding(16)
        .frame(width: 280)
    }
}

// MARK: - Nudge cues

private extension View {
    /// The border that says "this nudged": a few seconds' flash for any item that
    /// just nudged, and a slow pulse for an escalated Urgent.
    func nudgeEmphasis(tint: Color, marks: ItemMarks, cornerRadius: CGFloat) -> some View {
        modifier(NudgeEmphasis(tint: tint, marks: marks, cornerRadius: cornerRadius))
    }
}

private struct NudgeEmphasis: ViewModifier {
    let tint: Color
    let marks: ItemMarks
    let cornerRadius: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulseOn = false

    /// With Reduce Motion on, nothing moves: an escalated Urgent gets a steady,
    /// stronger border, and a flash is a steady border for its few seconds.
    private var borderOpacity: Double {
        if marks.escalated { return reduceMotion ? 1 : (pulseOn ? 1 : 0.25) }
        return marks.flashing ? 1 : 0
    }

    private var borderWidth: CGFloat {
        marks.escalated ? (reduceMotion ? 4 : 3) : 3
    }

    private var animation: Animation? {
        if reduceMotion { return nil }
        return marks.escalated
            ? .easeInOut(duration: 1.1).repeatForever(autoreverses: true)
            : .easeInOut(duration: 0.4)
    }

    func body(content: Content) -> some View {
        content
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius)
                    .strokeBorder(tint, lineWidth: borderWidth)
                    .opacity(borderOpacity)
                    .animation(animation, value: pulseOn)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.4), value: marks.flashing)
                    .allowsHitTesting(false)
            }
            .onChange(of: marks.escalated, initial: true) { _, escalated in
                pulseOn = escalated && !reduceMotion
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
    let title: String
    let onUndo: () -> Void

    var body: some View {
        HStack {
            Text("Done: \(title)")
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
