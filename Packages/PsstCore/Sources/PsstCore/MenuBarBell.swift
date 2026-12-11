import Foundation

/// The menu-bar bell (M12, approved as ACTION NEED #17). It rings briefly when
/// an Alert or Urgent nudge arrives, then shows a steady dot while any nudge
/// on screen is unanswered. It never moves without a nudge: a bell that wiggles
/// all the time is soon tuned out. Reduce Motion: the dot only, no ringing.
public enum MenuBarBell {
    public enum Mark: Equatable, Sendable {
        case none
        /// Some item on screen has an unanswered nudge.
        case waiting
        /// One of them is an escalated Urgent.
        case escalated
    }

    public static func mark(for items: [PsstItem], settings: NudgeSettings, now: Date) -> Mark {
        var mark = Mark.none
        for item in items where item.isActive && !item.isWaiting(at: now) && item.showsAwaitingMark {
            if NudgeScheduler.intensity(for: item, settings: settings) == .escalated { return .escalated }
            mark = .waiting
        }
        return mark
    }

    /// The SF Symbol shown at rest.
    public static func symbol(for mark: Mark) -> String {
        switch mark {
        case .none: "bell"
        case .waiting: "bell.badge"
        case .escalated: "bell.badge.fill"
        }
    }

    /// The symbol shown on the "swing" frames of a ring.
    public static let ringingSymbol = "bell.and.waves.left.and.right"

    /// How many frames a ring lasts (each alternates between the ringing and
    /// the resting symbol). Zero means don't ring.
    public static func ringFrames(escalated: Bool, reduceMotion: Bool) -> Int {
        if reduceMotion { return 0 }
        return escalated ? 10 : 6
    }

    /// The symbol for frame `index` of a ring (`index` from 0); the resting
    /// symbol once the ring is over.
    public static func symbol(frame index: Int, of frames: Int, resting: Mark) -> String {
        guard index < frames else { return symbol(for: resting) }
        return index.isMultiple(of: 2) ? ringingSymbol : symbol(for: resting)
    }
}
