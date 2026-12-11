import AppKit
import PsstCore

/// Drives the menu-bar bell's symbol (M12, ACTION NEED #17). The rules are
/// `MenuBarBell` in PsstCore; this only runs the frames and refreshes the mark.
@MainActor
@Observable
final class BellIcon {
    private(set) var symbol = MenuBarBell.symbol(for: .none)

    @ObservationIgnored private var resting = MenuBarBell.Mark.none
    @ObservationIgnored private var ringTimer: Timer?
    @ObservationIgnored private var frame = 0
    @ObservationIgnored private var frames = 0
    @ObservationIgnored private weak var store: ItemStore?
    @ObservationIgnored private var refreshTimer: Timer?

    func start(store: ItemStore) {
        self.store = store
        store.observeSaves { [weak self] _ in self?.refresh() }
        // A snooze ending can change the mark without a save.
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        refresh()
    }

    func refresh() {
        guard let store else { return }
        let mark = MenuBarBell.mark(for: store.items, settings: store.settings, now: store.currentDate())
        guard mark != resting else { return }
        resting = mark
        if ringTimer == nil { symbol = MenuBarBell.symbol(for: mark) }
    }

    /// An Alert or Urgent nudge just arrived (with or without sound).
    func ring(escalated: Bool) {
        refresh()
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        frames = MenuBarBell.ringFrames(escalated: escalated, reduceMotion: reduceMotion)
        frame = 0
        ringTimer?.invalidate()
        ringTimer = nil
        guard frames > 0 else { return }
        step()
        ringTimer = Timer.scheduledTimer(withTimeInterval: 0.18, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.step() }
        }
    }

    private func step() {
        symbol = MenuBarBell.symbol(frame: frame, of: frames, resting: resting)
        frame += 1
        if frame > frames {
            ringTimer?.invalidate()
            ringTimer = nil
            symbol = MenuBarBell.symbol(for: resting)
        }
    }
}
