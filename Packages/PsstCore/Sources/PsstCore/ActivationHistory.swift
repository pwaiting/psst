import Foundation

/// The order in which apps were brought to the front, most recent last.
///
/// Psst needs to know which app the user was in before Psst took the keyboard,
/// so it can hand the keyboard back. Asking "who is frontmost?" at the moment
/// of need is unreliable (Psst may already have activated, and the answer can
/// lag), so the app records each activation as it happens and looks here.
/// Plain process IDs keep this free of AppKit.
public struct ActivationHistory: Sendable {
    private var pids: [Int32] = []
    private let capacity: Int

    public init(capacity: Int = 8) {
        self.capacity = max(1, capacity)
    }

    /// Notes that `pid` was just activated. Activating an app again moves it to
    /// the front of the line rather than listing it twice.
    public mutating func record(_ pid: Int32) {
        pids.removeAll { $0 == pid }
        pids.append(pid)
        if pids.count > capacity { pids.removeFirst(pids.count - capacity) }
    }

    /// Apps activated before now, other than `pid`, most recent first. The
    /// caller takes the first one that is still running.
    public func recent(excluding pid: Int32) -> [Int32] {
        pids.reversed().filter { $0 != pid }
    }
}
