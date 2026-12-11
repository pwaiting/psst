import Foundation
import Testing
@testable import PsstCore

@Suite struct NotificationRulesTests {
    let now = Date(timeIntervalSince1970: 1_700_000_000)

    func waiting(_ priority: Priority = .alert) -> PsstItem {
        var item = PsstItem(title: "call the dentist", priority: priority, createdAt: now.addingTimeInterval(-3600))
        item.lastNudgedAt = now.addingTimeInterval(-60)
        item.awaitingAcknowledgement = true
        return item
    }

    @Test func permissionIsAskedOnlyForItemsThatNudge() {
        #expect(!NotificationRules.shouldAskPermission(for: .normal))
        #expect(NotificationRules.shouldAskPermission(for: .alert))
        #expect(NotificationRules.shouldAskPermission(for: .urgent))
    }

    @Test func aWaitingItemKeepsItsBanner() {
        #expect(NotificationRules.keepsBanner(for: waiting(), now: now))
    }

    @Test func everyAnswerTakesTheBannerDown() {
        var done = waiting(); done.status = .done
        var dropped = waiting(); dropped.status = .dropped
        var snoozed = waiting(); snoozed.snoozedUntil = now.addingTimeInterval(900)
        var gotIt = waiting(); gotIt.gotItAt = now
        var answered = waiting(); answered.awaitingAcknowledgement = false
        for item in [done, dropped, snoozed, gotIt, answered] {
            #expect(!NotificationRules.keepsBanner(for: item, now: now))
        }
        #expect(!NotificationRules.keepsBanner(for: nil, now: now), "an item that is gone")
    }

    @Test func onlyAnsweredBannersAreRemoved() {
        let keep = waiting()
        var done = waiting(); done.status = .done
        let gone = UUID()
        let remove = NotificationRules.bannersToRemove(
            posted: [keep.id, done.id, gone], items: [keep, done], now: now
        )
        #expect(remove == [done.id, gone])
    }

    @Test func itemBannersCarryTheTextUnlessHidden() {
        let item = waiting(.urgent)
        let shown = NotificationRules.text(for: .item(item.id), items: [item])
        #expect(shown == NotificationText(title: "Psst: Urgent", body: "call the dentist"))
        let hidden = NotificationRules.text(for: .item(item.id), items: [item], hideText: true)
        #expect(hidden?.body.contains("dentist") == false)
        #expect(hidden?.body == "An Urgent item is waiting for you")
    }

    @Test func aPromotedItemSaysSo() {
        var item = waiting(.urgent)
        item.escalatedAt = now
        #expect(NotificationRules.text(for: .item(item.id), items: [item])?.title == "Psst: Urgent (promoted from Alert)")
    }

    @Test func aSummaryHasACountAndNoText() {
        let text = NotificationRules.text(for: .summary(count: 5), items: [])
        #expect(text == NotificationText(title: "Psst", body: "5 items are waiting for you"))
    }

    @Test func aMissingItemHasNoBanner() {
        #expect(NotificationRules.text(for: .item(UUID()), items: []) == nil)
    }
}
