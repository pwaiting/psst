import AppKit
import OSLog
import SwiftUI
import PsstCore

private let log = Logger(subsystem: "com.pwaiting.Psst", category: "panel")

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
            NSApp.floatingPanel?.makeFirstResponder(nil)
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
            EditableTitle(title: item.title, font: .title2.weight(.semibold), lineLimit: nil, onCommit: onRename)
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

            EditableTitle(title: item.title, font: .body, lineLimit: 3, onCommit: onRename)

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

/// An item's text. Click to edit; Return or clicking away saves; Esc cancels.
/// A blank edit is rejected by the store and the original text stays.
private struct EditableTitle: View {
    let title: String
    let font: Font
    let lineLimit: Int?
    /// Returns false if the new text was rejected.
    let onCommit: (String) -> Bool

    @State private var isEditing = false
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        Group {
            if isEditing {
                TextField("", text: $draft, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(font)
                    .focused($focused)
                    .onSubmit(commit)
                    .onExitCommand(perform: cancel)
                    .onChange(of: focused) { _, isFocused in
                        if !isFocused { commit() }
                    }
                    .onAppear {
                        focused = true
                        // The field selects everything when it gains focus, so
                        // the first keystroke would replace the whole thought.
                        // Put the cursor at the end instead.
                        placeCursorAtEnd()
                    }
                    // If the view goes away mid-edit (the list reordered), the
                    // draft is saved rather than lost.
                    .onDisappear(perform: commit)
                    // Clicking into another app takes key status from the panel.
                    .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { note in
                        if note.object is FloatingPanel { commit() }
                    }
                    .padding(.horizontal, 4)
                    .padding(.vertical, 2)
                    .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                    .padding(.horizontal, -4)
                    .padding(.vertical, -2)
            } else {
                Text(title)
                    .font(font)
                    .lineLimit(lineLimit)
                    .fixedSize(horizontal: false, vertical: lineLimit == nil)
                    // The whole line is the click target, not just the glyphs.
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        // Show the field only once Psst really holds the keyboard.
                        // Otherwise someone could start typing into a field that
                        // isn't focused, and the keystrokes would go to whatever
                        // app is behind the panel.
                        Task { @MainActor in
                            guard await EditFocus.begin() else { return }
                            draft = title
                            isEditing = true
                        }
                    }
                    .help("Click to edit")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Moves the insertion point to the end of the text in the active field
    /// editor. Focus lands asynchronously, so try a few times.
    private func placeCursorAtEnd() {
        for delay in [0.0, 0.05, 0.15] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                guard let editor = NSApp.floatingPanel?.firstResponder as? NSTextView else { return }
                editor.setSelectedRange(NSRange(location: editor.string.utf16.count, length: 0))
            }
        }
    }

    private func commit() {
        guard isEditing else { return }
        isEditing = false
        _ = onCommit(draft)
        EditFocus.end()
    }

    private func cancel() {
        guard isEditing else { return }
        isEditing = false
        EditFocus.end()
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

private extension NSApplication {
    /// The floating panel. Looked up by type because `keyWindow` is nil while
    /// the app is inactive, which is the normal state for this panel.
    var floatingPanel: FloatingPanel? {
        windows.lazy.compactMap { $0 as? FloatingPanel }.first
    }
}

/// Takes keyboard focus for an inline edit and gives it back afterwards.
///
/// The panel normally never activates Psst, so clicking it doesn't disturb the
/// app the user is working in. Typing needs a real key window, so an edit
/// activates Psst and remembers who had focus. When the edit ends and Psst is
/// still active (Return, Esc, a click on blank space), that app gets focus
/// back. If the edit ended because the user switched to another app, we leave
/// their choice alone.
@MainActor
private enum EditFocus {
    private static var previousApp: NSRunningApplication?

    /// Activates Psst and waits (up to half a second) until the panel is
    /// really the key window. Returns false if that never happens, in which
    /// case no edit starts.
    static func begin() async -> Bool {
        guard let panel = NSApp.floatingPanel else { return false }
        let front = NSWorkspace.shared.frontmostApplication
        if let front, front.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            previousApp = front
        }
        NSApp.activate()
        panel.makeKey()
        for _ in 0..<20 {
            if NSApp.isActive && panel.isKeyWindow { return true }
            try? await Task.sleep(for: .milliseconds(25))
        }
        previousApp = nil
        return false
    }

    static func end() {
        defer { previousApp = nil }
        guard NSApp.isActive, let previousApp, !previousApp.isTerminated else { return }
        previousApp.activate()
    }
}
