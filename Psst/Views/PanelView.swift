import AppKit
import OSLog
import SwiftUI
import PsstCore

private let log = PsstLog.panel
private let editLog = PsstLog.edit

/// The floating panel's content: one large focus item, the rest smaller below.
struct PanelView: View {
    let store: ItemStore

    var body: some View {
        // Re-evaluate periodically so snoozed items reappear when their time
        // comes, even if nothing else changed.
        TimelineView(.periodic(from: .now, by: 30)) { timeline in
            PanelContent(store: store, tick: timeline.date)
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
                            onDone: { complete(focus, from: "focus card") },
                            onRename: { store.rename(focus.id, to: $0) }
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
                                    onDone: { complete(item, from: "row") },
                                    onRename: { store.rename(item.id, to: $0) }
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

private struct FocusCard: View {
    let item: PsstItem
    let onDone: () -> Void
    let onRename: (String) -> Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if item.priority != .normal {
                Text(item.priority.label.uppercased())
                    .font(.caption.weight(.bold))
                    .foregroundStyle(item.priority.labelColor)
            }
            EditableTitle(title: item.title, style: .focus, lineLimit: nil, onCommit: onRename)
            Button("Done", action: onDone)
                .controlSize(.large)
                .buttonStyle(.borderedProminent)
                .tint(item.priority == .normal ? .accentColor : item.priority.tint)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(item.priority.wash, in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .contain)
    }
}

private struct ItemRow: View {
    let item: PsstItem
    let onDone: () -> Void
    let onRename: (String) -> Bool

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Button(action: onDone) {
                Image(systemName: "circle")
                    .foregroundStyle(item.priority.tint)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Done: \(item.title)")

            EditableTitle(title: item.title, style: .row, lineLimit: 3, onCommit: onRename)

            if item.priority != .normal {
                Text(item.priority.label)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(item.priority.labelColor)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(item.priority.wash, in: RoundedRectangle(cornerRadius: 8))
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
