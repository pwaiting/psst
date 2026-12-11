import Foundation
import PsstCore
import WidgetKit

/// Keeps `widget.json` (beside `items.json`) up to date for the desktop widget
/// (M12) and asks WidgetKit to reload only when what the widget shows changed.
/// The widget never writes anything; Psst stays the only writer of its data.
@MainActor
final class WidgetSnapshotWriter {
    private let store: ItemStore
    private let hideText: @MainActor () -> Bool
    private let url: URL?
    private var last: WidgetSnapshot?
    private var timer: Timer?

    init(store: ItemStore, hideText: @escaping @MainActor () -> Bool) {
        self.store = store
        self.hideText = hideText
        url = try? FileItemStorage.defaultFileURL()
            .deletingLastPathComponent()
            .appendingPathComponent(WidgetSnapshot.fileName)
    }

    func start() {
        store.observeSaves { [weak self] _ in self?.update() }
        // Snoozes ending and similar changes that aren't saves.
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.update() }
        }
        update()
    }

    func update() {
        guard let url else { return }
        let now = store.currentDate()
        let snapshot = WidgetSnapshot.make(
            visible: store.visibleItems(),
            all: store.items,
            doneToday: store.doneToday().count,
            hideText: hideText(),
            now: now
        )
        if let last, Self.sameContent(last, snapshot) { return }
        do {
            try snapshot.write(to: url)
            last = snapshot
            WidgetCenter.shared.reloadAllTimelines()
            PsstLog.panel.notice("widget snapshot written: rows=\(snapshot.rows.count) total=\(snapshot.total) hidden=\(snapshot.textHidden, privacy: .public)")
        } catch {
            PsstLog.panel.notice("widget snapshot not written: \(error.localizedDescription, privacy: .public)")
        }
    }

    private static func sameContent(_ a: WidgetSnapshot, _ b: WidgetSnapshot) -> Bool {
        var a = a
        a.generatedAt = b.generatedAt
        return a == b
    }
}
