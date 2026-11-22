import Foundation

/// Which sound the app should play for a pass. Ordered quietest to loudest.
public enum SoundCue: Int, Comparable, Sendable {
    /// A soft chime for an Alert.
    case alert
    /// A firmer sound for an Urgent (including the nudge that just promoted an Alert).
    case urgent
    /// An Urgent that has been ignored enough times: louder and more insistent.
    case urgentEscalated

    public static func < (lhs: SoundCue, rhs: SoundCue) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

/// A macOS notification to post. It carries no text: the app layer looks the
/// item's title up when it posts, so this stays free of user content.
public enum NotificationDraft: Equatable, Sendable {
    /// One item. Its identifier is stable, so a repeat replaces the banner
    /// instead of stacking another.
    case item(PsstItem.ID)
    /// Several nudges at once (after waking or returning): one banner with a
    /// count instead of a burst.
    case summary(count: Int)

    public var identifier: String {
        switch self {
        case .item(let id): "psst.item.\(id.uuidString)"
        case .summary: "psst.summary"
        }
    }
}

/// What the app should do after one processing pass. Pure data: the app plays,
/// shows and posts it.
public struct DeliveryPlan: Equatable, Sendable {
    /// At most one sound per pass, the loudest needed. This is what stops a
    /// burst of stale sounds after waking, relaunching or returning.
    public var sound: SoundCue?
    /// Slide the panel in (or bring it forward) without taking focus.
    public var showPanel: Bool
    /// Items to flash briefly so the user can see which one nudged, in the order
    /// the nudges came (most urgent first). The lasting pulse of an escalated
    /// Urgent is derived from the item, not from this.
    public var highlight: [PsstItem.ID]
    /// Notifications to post, if the user allowed them.
    public var notifications: [NotificationDraft]

    public static let nothing = DeliveryPlan(sound: nil, showPanel: false, highlight: [], notifications: [])
}

public enum NudgeDelivery {
    /// More nudges than this in one pass become a single summary notification.
    public static let summaryThreshold = 3

    /// Builds the plan for one pass. Held nudges never reach this: they weren't
    /// processed, so they appear in a later pass, once the user is back.
    public static func plan(for nudges: [Nudge]) -> DeliveryPlan {
        guard !nudges.isEmpty else { return .nothing }

        let sound = nudges.map(cue(for:)).max()
        let notifications: [NotificationDraft] = nudges.count > summaryThreshold
            ? [.summary(count: nudges.count)]
            : nudges.map { .item($0.itemID) }
        return DeliveryPlan(
            sound: sound,
            showPanel: true,
            highlight: nudges.map(\.itemID),
            notifications: notifications
        )
    }

    static func cue(for nudge: Nudge) -> SoundCue {
        switch (nudge.priority, nudge.intensity) {
        case (.normal, _): .alert  // never nudged; defensive only
        case (.alert, _): .alert
        case (.urgent, .standard): .urgent
        case (.urgent, .escalated): .urgentEscalated
        }
    }
}
