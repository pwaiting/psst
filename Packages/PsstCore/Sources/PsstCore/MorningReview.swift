import Foundation

/// The morning screen: yesterday's (or older) unfinished items, each answered
/// with Keep, Drop or Later, plus a kind word about yesterday. Built by
/// `ItemStore.morningReview()`.
public struct MorningReview: Equatable, Sendable {
    /// Items still waiting for a choice, oldest first.
    public let items: [PsstItem]
    /// How many items were finished yesterday ("Yesterday you finished 6").
    public let finishedYesterday: Int

    /// More than this many items waiting, and "Fresh start" is offered.
    public static let freshStartThreshold = 5

    public init(items: [PsstItem], finishedYesterday: Int) {
        self.items = items
        self.finishedYesterday = finishedYesterday
    }

    /// Fresh start moves everything except Urgent items to Later.
    public static func freshStartMoves(_ item: PsstItem) -> Bool {
        item.priority != .urgent
    }

    /// Offered when the pile is big enough to feel heavy, and there is
    /// something it would move.
    public var offersFreshStart: Bool {
        items.count > Self.freshStartThreshold && items.contains(where: Self.freshStartMoves)
    }

    /// How many items Fresh start would move.
    public var freshStartCount: Int {
        items.filter(Self.freshStartMoves).count
    }

    /// The headline. Never a reproach: the pile is just what's there.
    public var greeting: String {
        let count = items.count
        let pile = count == 1 ? "1 thing from before today" : "\(count) things from before today"
        return "Good morning. \(pile)."
    }

    /// A line about yesterday, or nil if nothing was finished (no "you did
    /// nothing" message, ever).
    public var yesterdayLine: String? {
        switch finishedYesterday {
        case 0: nil
        case 1: "Yesterday you finished 1 thing."
        default: "Yesterday you finished \(finishedYesterday) things."
        }
    }
}

/// What `ItemStore.freshStart(until:)` changed, so Undo can put it back.
public struct FreshStartUndo: Equatable, Sendable {
    public let before: [PsstItem]
    public let until: Date
    let previousCarryoverDay: Date?
    let previousHandled: Set<PsstItem.ID>

    public var count: Int { before.count }
}
