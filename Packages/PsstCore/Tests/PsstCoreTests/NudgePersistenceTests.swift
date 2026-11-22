import Foundation
import Testing
@testable import PsstCore

/// Principle #1 for nudges: bookkeeping is saved like any other change, a failed
/// save loses nothing, and relaunching neither misses a nudge nor fires one twice.
@MainActor
@Suite final class NudgePersistenceTests {
    var current = Date(timeIntervalSince1970: 1_700_000_000)
    let storage = InMemoryItemStorage()

    func launch(_ storage: ItemStorage? = nil) throws -> ItemStore {
        try ItemStore(storage: storage ?? self.storage, now: { [unowned self] in self.current })
    }

    func advance(minutes: Double) { current = current.addingTimeInterval(minutes * 60) }

    // MARK: - Relaunching

    @Test func bookkeepingSurvivesARelaunchAndNothingFiresTwice() throws {
        var store = try launch()
        let alert = try #require(store.add(title: "alert", priority: .alert))
        let urgent = try #require(store.add(title: "urgent", priority: .urgent))
        for _ in 0..<2 {
            advance(minutes: 30)
            store.processDueNudges()
        }
        store.gotIt(alert.id)
        let before = (store.item(id: alert.id), store.item(id: urgent.id))

        store = try launch()  // quit and relaunch at the same moment
        #expect((store.item(id: alert.id), store.item(id: urgent.id)) == before)
        #expect(store.item(id: alert.id)?.showsAwaitingMark == false, "Got it survives too")
        #expect(store.processDueNudges().isEmpty, "already nudged: not again on launch")

        advance(minutes: 10)  // the Urgent's next repeat
        #expect(store.processDueNudges().map(\.itemID) == [urgent.id])
    }

    @Test func escalationSurvivesARelaunch() throws {
        var store = try launch()
        let item = try #require(store.add(title: "x", priority: .urgent))
        for _ in 0..<4 {
            advance(minutes: 10)
            store.processDueNudges()
        }
        let settings = store.settings
        #expect(NudgeScheduler.intensity(for: try #require(store.item(id: item.id)), settings: settings) == .escalated)

        store = try launch()
        #expect(NudgeScheduler.intensity(for: try #require(store.item(id: item.id)), settings: settings) == .escalated)
    }

    @Test func aNudgeDueWhileQuitIsDeliveredOnceOnLaunchAndCountsNothing() throws {
        var store = try launch()
        let alert = try #require(store.add(title: "a", priority: .alert))
        let urgent = try #require(store.add(title: "u", priority: .urgent))
        let normal = try #require(store.add(title: "n"))
        advance(minutes: 30)
        store.processDueNudges()
        let counts = (store.item(id: alert.id)?.ignoredNudges, store.item(id: urgent.id)?.ignoredNudges)

        advance(minutes: 600)  // Psst isn't running for ten hours
        store = try launch()
        let nudges = store.processDueNudges()
        #expect(Set(nudges.map(\.itemID)) == [alert.id, urgent.id], "none missed, Normal never")
        #expect(nudges.count == 2, "one each, not twenty")
        #expect(nudges.allSatisfy { $0.wasLate && $0.uncounted })
        #expect(store.item(id: alert.id)?.ignoredNudges == counts.0)
        #expect(store.item(id: urgent.id)?.ignoredNudges == counts.1)
        #expect(store.item(id: normal.id)?.lastNudgedAt == nil)
        #expect(store.processDueNudges().isEmpty)

        store = try launch()
        #expect(store.processDueNudges().isEmpty, "and relaunching again doesn't repeat it")
    }

    @Test func aSnoozeThatEndedWhileQuitNudgesOnLaunchAndOneStillRunningStaysHidden() throws {
        var store = try launch()
        let ended = try #require(store.add(title: "ended", priority: .urgent))
        let running = try #require(store.add(title: "running", priority: .urgent))
        try store.snooze(ended.id, until: current.addingTimeInterval(3600))
        try store.snooze(running.id, until: current.addingTimeInterval(8 * 3600))

        advance(minutes: 120)
        store = try launch()
        let nudges = store.processDueNudges()
        #expect(nudges.map(\.itemID) == [ended.id])
        #expect(store.visibleItems().map(\.id) == [ended.id])
        #expect(store.snoozedItems().map(\.id) == [running.id])
    }

    @Test func aHeldItemIsRememberedOnlyByTheClockAfterARelaunch() throws {
        // The engine's "held" memory is in-memory; across a relaunch the late-nudge
        // rule does the same job for any real absence.
        var store = try launch()
        let item = try #require(store.add(title: "a", priority: .alert))
        let idle = FakeIdleSource()
        idle.value = PresenceSample(screenLocked: false, idleSeconds: 0)
        var engine = NudgeEngine(store: store, idleSource: idle)
        advance(minutes: 30)
        _ = engine.run()  // first nudge
        advance(minutes: 30)
        idle.value = PresenceSample(screenLocked: true, idleSeconds: 0)
        #expect(engine.run().held == [item.id])

        advance(minutes: 300)  // quit while the screen was locked, relaunch much later
        store = try launch()
        idle.value = PresenceSample(screenLocked: false, idleSeconds: 0)
        engine = NudgeEngine(store: store, idleSource: idle)
        let run = engine.run()
        #expect(run.nudges.count == 1)
        #expect(run.nudges.first?.uncounted == true)
        #expect(store.item(id: item.id)?.ignoredNudges == 0)
    }

    // MARK: - Saving

    @Test func nudgesAreSavedBeforeTheyAreReturned() throws {
        let store = try launch()
        let item = try #require(store.add(title: "x", priority: .urgent))
        advance(minutes: 10)
        let nudges = store.processDueNudges()
        #expect(nudges.count == 1)
        // By the time the app can act on the nudge, the bookkeeping is already on disk.
        #expect(storage.saved?.items.first { $0.id == item.id }?.lastNudgedAt == current)
        #expect(storage.saved?.items.first { $0.id == item.id }?.awaitingAcknowledgement == true)
    }

    @Test func nudgeOnlySavesLeaveEverythingTheUserWroteAlone() throws {
        let store = try launch()
        let a = try #require(store.add(title: "  keep my\nspacing  ", priority: .alert))
        let u = try #require(store.add(title: "urgent", priority: .urgent))
        let n = try #require(store.add(title: "normal"))
        let done = try #require(store.add(title: "finished", priority: .alert))
        store.complete(done.id)
        store.completeCarryover()
        let day = store.lastCarryoverDay

        func essentials(_ document: ItemDocument) -> [String] {
            document.items.map { "\($0.id)|\($0.title)|\($0.status.rawValue)|\($0.createdAt.timeIntervalSince1970)|\($0.resolvedAt?.timeIntervalSince1970 ?? -1)" }
        }
        let before = try #require(storage.saved)

        for _ in 0..<12 {
            advance(minutes: 10)
            store.processDueNudges()
        }
        store.gotIt(a.id)
        try store.snooze(u.id, until: current.addingTimeInterval(3600))

        let after = try #require(storage.saved)
        #expect(essentials(after) == essentials(before))
        #expect(after.lastCarryoverDay == day)
        #expect(after.items.first { $0.id == a.id }?.title == "  keep my\nspacing  ")
        #expect(after.items.first { $0.id == n.id }?.lastNudgedAt == nil)
        #expect(after.items.count == 4)
    }

    // MARK: - A failed save loses nothing

    @Test func aFailedNudgeSaveKeepsEverythingInMemoryAndRetriesOnTheNextChange() throws {
        let store = try launch()
        let alert = try #require(store.add(title: "alert", priority: .alert))
        let urgent = try #require(store.add(title: "urgent", priority: .urgent))
        advance(minutes: 10)
        let savedBefore = try #require(storage.saved)

        storage.failSaves = true
        let nudges = store.processDueNudges()
        #expect(nudges.map(\.itemID) == [urgent.id], "the nudge still happens")
        #expect(store.lastSaveError != nil)
        #expect(store.items.map(\.title) == ["alert", "urgent"], "nothing lost in memory")
        #expect(store.item(id: urgent.id)?.lastNudgedAt == current)
        #expect(storage.saved == savedBefore, "the stored copy is untouched, not half-written")

        // A relaunch now sees the older (complete) state: no item lost, and the
        // worst case is that one nudge is repeated.
        let relaunched = try launch()
        #expect(Set(relaunched.items.map(\.id)) == [alert.id, urgent.id])

        storage.failSaves = false
        store.add(title: "later thought")  // the next change retries the whole document
        #expect(store.lastSaveError == nil)
        let saved = try #require(storage.saved)
        #expect(saved.items.count == 3)
        #expect(saved.items.first { $0.id == urgent.id }?.lastNudgedAt == current, "bookkeeping caught up")
    }

    @Test func aFailedGotItOrSnoozeSaveIsNotLostEither() throws {
        let store = try launch()
        let item = try #require(store.add(title: "x", priority: .alert))
        advance(minutes: 30)
        store.processDueNudges()

        storage.failSaves = true
        store.gotIt(item.id)
        #expect(store.lastSaveError != nil)
        #expect(store.item(id: item.id)?.gotItAt == current)

        storage.failSaves = false
        store.retrySave()
        #expect(store.lastSaveError == nil)
        #expect(storage.saved?.items.first?.gotItAt == current)
    }

    @Test func aFailedWriteToARealFileLeavesTheFileIntactAndReadable() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PsstNudgeTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory.path)
            try? FileManager.default.removeItem(at: directory)
        }
        let fileURL = directory.appendingPathComponent("items.json")
        let file = FileItemStorage(fileURL: fileURL)

        let store = try launch(file)
        let item = try #require(store.add(title: "precious", priority: .urgent))
        let bytesBefore = try Data(contentsOf: fileURL)

        // The folder becomes read-only: the atomic write can't create its temp file.
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: directory.path)
        advance(minutes: 10)
        let nudges = store.processDueNudges()
        #expect(nudges.count == 1)
        #expect(store.lastSaveError != nil)

        #expect(try Data(contentsOf: fileURL) == bytesBefore, "byte-for-byte unchanged")
        let reloaded = try FileItemStorage(fileURL: fileURL).load()
        #expect(reloaded.outcome == .loaded)
        #expect(reloaded.document.items.map(\.title) == ["precious"])

        // Once writing works again, the next change saves everything, bookkeeping included.
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory.path)
        store.retrySave()
        #expect(store.lastSaveError == nil)
        let healed = try FileItemStorage(fileURL: fileURL).load()
        #expect(healed.document.items.first { $0.id == item.id }?.lastNudgedAt == current)
    }
}
