import Foundation

/// What an item's card should show and offer about nudges. Pure, derived from
/// the item alone, so the rules (Got it is Alert-only, Urgent has no dismiss,
/// escalation pulses) are tested here rather than inside the panel.
public struct NudgeCues: Equatable, Sendable {
    /// The latest nudge hasn't been answered or quieted with Got it: show the
    /// "waiting for you" mark.
    public let awaiting: Bool
    /// An Urgent (native or promoted) ignored enough times to be louder: pulse.
    public let escalated: Bool
    /// An Alert that was automatically promoted to Urgent: show that.
    public let promoted: Bool
    /// Show "Got it". Alert only, and only while there is a nudge to quiet.
    /// Never for Urgent: it has no dismiss.
    public let offersGotIt: Bool
    /// Show "Snooze…". Alert and Urgent items; Normal items never nudge.
    public let offersSnooze: Bool

    public init(item: PsstItem, settings: NudgeSettings) {
        let awaiting = item.isActive && item.showsAwaitingMark
        self.awaiting = awaiting
        self.escalated = item.isActive
            && NudgeScheduler.intensity(for: item, settings: settings) == .escalated
        self.promoted = item.priority == .urgent && item.escalatedAt != nil
        self.offersGotIt = item.isActive && item.priority == .alert && awaiting
        self.offersSnooze = item.isActive && item.priority != .normal
    }
}
