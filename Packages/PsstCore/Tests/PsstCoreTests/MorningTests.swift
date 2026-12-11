import Foundation
import Testing
@testable import PsstCore

/// Milestone 6: morning carryover, Done today, Fresh start, and the
/// "keeps getting pushed back" prompt.
@MainActor
@Suite final class MorningTests {
    // 2023-11-14 22:13 UTC; the calendar is UTC.
    var current = Date(timeIntervalSince1970: 1_700_000_000)
    let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    func makeStore(_ storage: ItemStorage = InMemoryItemStorage()) throws -> ItemStore {
        try ItemStore(storage: storage, calendar: calendar, now: { [unowned self] in self.current })
    }

    func advance(hours: Double) { current = current.addingTimeInterval(hours * 3600) }

    /// Next morning at 08:00.
    func nextMorning() {
        let start = calendar.startOfDay(for: current)
        current = calendar.date(byAdding: .hour, value: 32, to: start)!
    }

    // MARK: - Review

    @Test func nothingToReviewOnTheFirstDay() throws {
        let store = try makeStore()
        store.add(title: "a")
        #expect(store.morningReview() == nil)
    }

    @Test func theReviewListsYesterdaysItemsAndYesterdaysCount() throws {
        let store = try makeStore()
        let open = try #require(store.add(title: "open"))
        let finished = try #require(store.add(title: "finished"))
        store.complete(finished.id)
        nextMorning()
        let review = try #require(store.morningReview())
        #expect(review.items.map(\.id) == [open.id])
        #expect(review.finishedYesterday == 1)
        #expect(review.yesterdayLine == "Yesterday you finished 1 thing.")
        #expect(review.greeting == "Good morning. 1 thing from before today.")
    }

    @Test func noYesterdayLineWhenNothingWasFinished() {
        #expect(MorningReview(items: [], finishedYesterday: 0).yesterdayLine == nil)
        #expect(MorningReview(items: [], finishedYesterday: 6).yesterdayLine == "Yesterday you finished 6 things.")
    }

    @Test func keepDropAndLaterEachAnswerOneItemAndTheLastEndsTheReview() throws {
        let store = try makeStore()
        let keep = try #require(store.add(title: "keep"))
        let drop = try #require(store.add(title: "drop"))
        let later = try #require(store.add(title: "later"))
        nextMorning()

        store.carryoverKeep(keep.id)
        #expect(store.morningReview()?.items.map(\.id) == [drop.id, later.id])
        #expect(store.item(id: keep.id)?.deferrals == 1)
        #expect(store.item(id: keep.id)?.isActive == true)

        let before = store.carryoverDrop(drop.id)
        #expect(before?.status == .active)
        #expect(store.item(id: drop.id)?.status == .dropped, "dropped, never deleted")
        #expect(store.morningReview()?.items.map(\.id) == [later.id])

        try store.carryoverLater(later.id, until: current.addingTimeInterval(3600))
        #expect(store.morningReview() == nil)
        #expect(store.pendingCarryover().isEmpty, "the review is complete for today")
        #expect(store.item(id: later.id)?.deferrals == 1)

        nextMorning()
        #expect(store.morningReview()?.items.map(\.id).contains(keep.id) == true, "Keep comes back each morning")
    }

    @Test func undoOfADropInTheReviewBringsTheItemBack() throws {
        let store = try makeStore()
        let item = try #require(store.add(title: "x"))
        nextMorning()
        let before = try #require(store.carryoverDrop(item.id))
        store.undoResolve(restoring: before)
        #expect(store.item(id: item.id)?.isActive == true)
    }

    @Test func keepTheRestEndsTheReviewAndCountsEachAsCarried() throws {
        let store = try makeStore()
        let a = try #require(store.add(title: "a"))
        let b = try #require(store.add(title: "b"))
        nextMorning()
        store.keepRestOfCarryover()
        #expect(store.morningReview() == nil)
        #expect(store.item(id: a.id)?.deferrals == 1)
        #expect(store.item(id: b.id)?.deferrals == 1)
    }

    @Test func theReviewSurvivesARelaunchUntilFinished() throws {
        let storage = InMemoryItemStorage()
        let first = try makeStore(storage)
        let a = try #require(first.add(title: "a"))
        first.add(title: "b")
        nextMorning()
        first.carryoverKeep(a.id)

        let second = try makeStore(storage)
        #expect(second.morningReview()?.items.count == 2, "a restart offers the whole review again")
    }

    // MARK: - Fresh start

    @Test func freshStartIsOfferedOnlyForABigPile() throws {
        let store = try makeStore()
        for i in 0..<5 { store.add(title: "\(i)") }
        nextMorning()
        #expect(store.morningReview()?.offersFreshStart == false, "5 is not a pile")
        store.add(title: "today")  // today's items aren't carried
        #expect(store.morningReview()?.offersFreshStart == false)

        let big = try makeStore()
        for i in 0..<6 { big.add(title: "\(i)") }
        nextMorning()
        #expect(big.morningReview()?.offersFreshStart == true)
    }

    @Test func freshStartMovesAllButUrgentAndUndoPutsThemBack() throws {
        let storage = InMemoryItemStorage()
        let store = try makeStore(storage)
        var normal: [PsstItem.ID] = []
        for i in 0..<6 { normal.append(try #require(store.add(title: "\(i)", priority: i == 0 ? .alert : .normal)).id) }
        let urgent = try #require(store.add(title: "u", priority: .urgent))
        nextMorning()
        let until = current.addingTimeInterval(86_400)

        let undo = try store.freshStart(until: until)
        #expect(undo.count == 6)
        for id in normal { #expect(store.item(id: id)?.snoozedUntil == until) }
        #expect(store.morningReview()?.items.map(\.id) == [urgent.id], "Urgent stays to be answered")
        #expect(storage.saved?.items.filter { $0.snoozedUntil == until }.count == 6, "saved at once")

        store.undoFreshStart(undo)
        for id in normal { #expect(store.item(id: id)?.snoozedUntil == nil) }
        #expect(store.morningReview()?.items.count == 7)
    }

    @Test func freshStartWithNoUrgentItemsEndsTheReview() throws {
        let store = try makeStore()
        for i in 0..<6 { store.add(title: "\(i)") }
        nextMorning()
        _ = try store.freshStart(until: current.addingTimeInterval(3600))
        #expect(store.morningReview() == nil)
        #expect(store.pendingCarryover().isEmpty)
    }

    @Test func undoFreshStartLeavesAloneAnItemChangedSince() throws {
        let store = try makeStore()
        var ids: [PsstItem.ID] = []
        for i in 0..<6 { ids.append(try #require(store.add(title: "\(i)")).id) }
        nextMorning()
        let undo = try store.freshStart(until: current.addingTimeInterval(3600))
        store.complete(ids[0])
        store.undoFreshStart(undo)
        #expect(store.item(id: ids[0])?.status == .done)
        #expect(store.item(id: ids[1])?.snoozedUntil == nil)
    }

    @Test func freshStartNeedsAFutureTime() throws {
        let store = try makeStore()
        store.add(title: "a")
        nextMorning()
        #expect(throws: SnoozeError.timeNotInFuture) { try store.freshStart(until: self.current) }
    }

    // MARK: - Done today

    @Test func doneTodayListsTodaysFinishedItemsNewestFirstAndResetsAtMidnight() throws {
        let store = try makeStore()
        let a = try #require(store.add(title: "a"))
        let b = try #require(store.add(title: "b"))
        let dropped = try #require(store.add(title: "dropped"))
        store.complete(a.id)
        advance(hours: 0.1)
        store.complete(b.id)
        store.drop(dropped.id)
        #expect(store.doneToday().map(\.id) == [b.id, a.id], "dropped items aren't 'done'")

        nextMorning()
        #expect(store.doneToday().isEmpty)
        #expect(store.finishedYesterday().count == 2)
    }

    // MARK: - Keeps getting pushed back

    @Test func theRethinkPromptAppearsAfterThreePushesBack() throws {
        let store = try makeStore()
        let item = try #require(store.add(title: "x", priority: .alert))
        for _ in 0..<2 {
            try store.snooze(item.id, until: current.addingTimeInterval(60))
            advance(hours: 0.1)
        }
        #expect(store.item(id: item.id)?.offersRethink == false)
        try store.snooze(item.id, until: current.addingTimeInterval(60))
        #expect(store.item(id: item.id)?.offersRethink == true)
    }

    @Test func morningCarryoversCountAsPushesBack() throws {
        let store = try makeStore()
        let item = try #require(store.add(title: "x"))
        for _ in 0..<3 {
            nextMorning()
            store.carryoverKeep(item.id)
        }
        #expect(store.item(id: item.id)?.offersRethink == true)
    }

    @Test func keepGoingAndCommittingToATimeResetTheCount() throws {
        let store = try makeStore()
        let item = try #require(store.add(title: "x"))
        for _ in 0..<3 { try store.snooze(item.id, until: current.addingTimeInterval(60)) }
        store.keepGoing(item.id)
        #expect(store.item(id: item.id)?.deferrals == 0)

        for _ in 0..<3 { try store.snooze(item.id, until: current.addingTimeInterval(60)) }
        try store.commit(item.id, until: current.addingTimeInterval(7200))
        let committed = try #require(store.item(id: item.id))
        #expect(committed.deferrals == 0)
        #expect(committed.snoozedUntil == current.addingTimeInterval(7200))
    }

    @Test func aDoneItemNeverOffersTheRethink() throws {
        var item = PsstItem(title: "x", createdAt: current)
        item.deferrals = 9
        item.status = .done
        #expect(!item.offersRethink)
    }

    @Test func oldFilesWithoutTheCountStillOpen() throws {
        let item = PsstItem(title: "x", createdAt: current)
        var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(item)) as? [String: Any])
        object.removeValue(forKey: "deferrals")
        object.removeValue(forKey: "ignoredNudges")
        object.removeValue(forKey: "awaitingAcknowledgement")
        let data = try JSONSerialization.data(withJSONObject: object)
        let decoded = try JSONDecoder().decode(PsstItem.self, from: data)
        #expect(decoded.deferrals == 0)
        #expect(decoded.ignoredNudges == 0)
        #expect(decoded.title == "x")
    }
}
