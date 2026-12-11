import Foundation

/// What an item's card should show and offer about nudges. Pure, derived from
/// the item alone, so the rules (Got it is Alert-only, Urgent has no dismiss,
/// escalation pulses) are tested here rather than inside the panel.
public struct NudgeCues: Equatable, Sendable {
    /// The pulsing border around an item while a nudge waits for the user. The
    /// view draws exactly this and decides nothing itself.
    public enum Pulse: Equatable, Sendable {
        /// Nothing waiting: no border.
        case none
        /// A nudge is unanswered: a slow pulse in the priority's colour. Stops
        /// on Got it, Done, Snooze or a priority change; the next nudge brings
        /// it back.
        case waitingPulse
        /// An escalated Urgent is unanswered: faster, thicker and red, so it
        /// can't be mistaken for an ordinary waiting pulse.
        case escalatedPulse
    }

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
    /// The border to draw while a nudge is unanswered.
    public let pulse: Pulse
    /// Show "Start" (M10): Alert and Urgent items not already in a block.
    public let offersStart: Bool
    /// A Start block is running: show the time left instead of Start.
    public let focusing: Bool
    /// A Start block ended: ask Done, More time or Stuck.
    public let checkIn: Bool

    /// `now` is only used to leave out an item hidden by a snooze that hasn't
    /// ended: it isn't on screen, so it never pulses.
    public init(item: PsstItem, settings: NudgeSettings, now: Date) {
        let awaiting = item.isActive && item.showsAwaitingMark
        self.awaiting = awaiting
        self.escalated = item.isActive
            && NudgeScheduler.intensity(for: item, settings: settings) == .escalated
        self.promoted = item.priority == .urgent && item.escalatedAt != nil
        self.offersGotIt = item.isActive && item.priority == .alert && awaiting
        self.offersSnooze = item.isActive && item.priority != .normal
        self.focusing = item.isFocusing(at: now)
        self.checkIn = item.isCheckInDue(at: now)
        self.offersStart = item.isActive && item.priority != .normal && !focusing && !checkIn
            && !item.isWaiting(at: now)
        if awaiting, item.priority != .normal, !item.isSnoozed(at: now) {
            self.pulse = self.escalated ? .escalatedPulse : .waitingPulse
        } else {
            self.pulse = .none
        }
    }
}
