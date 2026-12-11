import Foundation

/// The words of one macOS notification.
public struct NotificationText: Equatable, Sendable {
    public var title: String
    public var body: String
}

/// Pure rules for Psst's secondary channel, macOS notifications. The app layer
/// (`NotificationService`) only posts and removes what these say.
public enum NotificationRules {
    /// Permission is asked for once, when the first item that can nudge is
    /// captured (Alert or Urgent), never at launch and never for Normal items.
    public static func shouldAskPermission(for priority: Priority) -> Bool {
        priority != .normal
    }

    /// A delivered banner stays only while its item is still waiting for an
    /// answer: active, not snoozed, and its latest nudge not answered or quieted
    /// with Got it. Done, Snooze, Got it, Drop and a priority change all remove it.
    public static func keepsBanner(for item: PsstItem?, now: Date) -> Bool {
        guard let item, item.isActive, !item.isSnoozed(at: now) else { return false }
        return item.showsAwaitingMark
    }

    /// Which of the posted item banners should be taken down now.
    public static func bannersToRemove(
        posted: Set<PsstItem.ID>,
        items: [PsstItem],
        now: Date
    ) -> Set<PsstItem.ID> {
        let byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return posted.filter { !keepsBanner(for: byID[$0], now: now) }
    }

    /// What a notification says. Item banners carry the item's text, because a
    /// vague banner is useless, unless `hideText` is on (Settings), when they
    /// say only the priority. Returns nil for an item that no longer exists.
    public static func text(
        for draft: NotificationDraft,
        items: [PsstItem],
        hideText: Bool = false
    ) -> NotificationText? {
        switch draft {
        case .summary(let count):
            return NotificationText(title: "Psst", body: "\(count) items are waiting for you")
        case .item(let id):
            guard let item = items.first(where: { $0.id == id }) else { return nil }
            let label = item.priority == .urgent ? "Urgent" : "Alert"
            let title = item.escalatedAt != nil && item.priority == .urgent
                ? "Psst: Urgent (promoted from Alert)"
                : "Psst: \(label)"
            let body = hideText ? "An \(label) item is waiting for you" : item.title
            return NotificationText(title: title, body: body)
        }
    }
}
