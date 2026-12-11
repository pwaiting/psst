import Foundation
import Testing
@testable import PsstCore

@Suite struct AppSettingsTests {
    @Test func defaultsMatchTheShippedBehaviour() {
        let s = AppSettings()
        #expect(s.alertIntervalMinutes == 30)
        #expect(s.urgentIntervalMinutes == 10)
        #expect(s.countdownStyle == .off)
        #expect(s.celebration)
        #expect(!s.hideNotificationText)
        #expect(!s.quietHours.enabled)
        let n = s.nudgeSettings()
        #expect(n.alertInterval == 1800)
        #expect(n.urgentInterval == 600)
    }

    @Test func anEmptyOrPartialFileOpensWithDefaults() throws {
        let empty = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(empty == AppSettings())
        let partial = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"alertIntervalMinutes": 5, "mystery": 1}"#.utf8))
        #expect(partial.alertIntervalMinutes == 5)
        #expect(partial.urgentIntervalMinutes == 10)
    }

    @Test func theRemindersInboxIsOffUntilTurnedOnAndSurvivesARoundTrip() throws {
        #expect(!AppSettings().remindersInbox)
        #expect(!AppSettings().calendarHold)
        var s = AppSettings()
        s.remindersInbox = true
        s.calendarHold = true
        let back = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(s))
        #expect(back.remindersInbox)
        #expect(back.calendarHold)
    }

    @Test func aWrongTypeForOneFieldOnlyLosesThatField() throws {
        let s = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"alertIntervalMinutes": "lots", "celebration": false}"#.utf8))
        #expect(s.alertIntervalMinutes == 30)
        #expect(s.celebration == false)
    }

    @Test func valuesArePulledIntoRange() {
        var s = AppSettings()
        s.alertIntervalMinutes = 0
        s.urgentIntervalMinutes = 10_000
        s.upNextLimit = -2
        s.alertSound = "Kazoo"
        let n = s.normalized()
        #expect(n.alertIntervalMinutes == 1)
        #expect(n.urgentIntervalMinutes == 120)
        #expect(n.upNextLimit == 0)
        #expect(n.alertSound == "Glass")
    }

    @Test func nudgeSettingsKeepWhatSettingsDoesNotCover() {
        var base = NudgeSettings()
        base.lateTolerance = 7
        var s = AppSettings()
        s.alertIntervalMinutes = 2
        let n = s.nudgeSettings(base: base)
        #expect(n.alertInterval == 120)
        #expect(n.lateTolerance == 7)
    }

    @Test func eachCueHasItsSound() {
        var s = AppSettings()
        s.urgentSound = "Ping"
        #expect(s.soundName(for: .alert) == "Glass")
        #expect(s.soundName(for: .urgent) == "Ping")
        #expect(s.soundName(for: .urgentEscalated) == "Sosumi")
    }
}

@Suite struct QuietHoursTests {
    var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    func at(_ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: hour, minute: minute))!
    }

    @Test func offMeansNeverQuiet() {
        #expect(!QuietHours(enabled: false).contains(at(23), calendar: calendar))
    }

    @Test func anOvernightPeriodWrapsMidnight() {
        let q = QuietHours(enabled: true, startMinute: 22 * 60, endMinute: 7 * 60)
        #expect(q.contains(at(22), calendar: calendar))
        #expect(q.contains(at(23, 59), calendar: calendar))
        #expect(q.contains(at(3), calendar: calendar))
        #expect(q.contains(at(6, 59), calendar: calendar))
        #expect(!q.contains(at(7), calendar: calendar), "the end is not quiet")
        #expect(!q.contains(at(12), calendar: calendar))
        #expect(!q.contains(at(21, 59), calendar: calendar))
    }

    @Test func aDaytimePeriod() {
        let q = QuietHours(enabled: true, startMinute: 12 * 60, endMinute: 13 * 60)
        #expect(q.contains(at(12, 30), calendar: calendar))
        #expect(!q.contains(at(13), calendar: calendar))
        #expect(!q.contains(at(11, 59), calendar: calendar))
    }

    @Test func anEmptyPeriodIsNeverQuiet() {
        #expect(!QuietHours(enabled: true, startMinute: 600, endMinute: 600).contains(at(10), calendar: calendar))
    }

    @Test func theQuietRule() {
        #expect(QuietRule.treatment(for: .alert, presence: .deliver) == .hold)
        #expect(QuietRule.treatment(for: .urgent, presence: .deliver) == .deliverUncounted)
        #expect(QuietRule.treatment(for: .urgent, presence: .hold) == .hold, "presence holds win")
        #expect(QuietRule.treatment(for: .alert, presence: .deliverUncounted) == .hold)
    }
}

@MainActor
@Suite final class SettingsStoreTests {
    @Test func changesAreSavedAndReported() {
        let storage = InMemorySettingsStorage()
        let store = SettingsStore(storage: storage)
        var seen: [AppSettings] = []
        store.observe { seen.append($0) }
        store.update { $0.alertIntervalMinutes = 5 }
        #expect(storage.saved?.alertIntervalMinutes == 5)
        #expect(seen.count == 1)
        store.update { $0.alertIntervalMinutes = 5 }
        #expect(seen.count == 1, "no change, no report")
    }

    @Test func aFailedSaveKeepsTheChangeAndRetriesNextTime() {
        let storage = InMemorySettingsStorage()
        let store = SettingsStore(storage: storage)
        storage.failSaves = true
        store.update { $0.celebration = false }
        #expect(store.settings.celebration == false)
        #expect(store.lastSaveError != nil)
        storage.failSaves = false
        store.update { $0.hideNotificationText = true }
        #expect(storage.saved?.celebration == false)
        #expect(store.lastSaveError == nil)
    }

    @Test func anUnreadableFileIsMovedAsideNotOverwritten() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("PsstSettings-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("settings.json")
        try Data("not json".utf8).write(to: url)

        let store = SettingsStore(storage: FileSettingsStorage(fileURL: url))
        #expect(store.settings == AppSettings())
        let preserved = try #require(store.preservedUnreadableFile)
        #expect(try String(contentsOf: preserved, encoding: .utf8) == "not json")

        store.update { $0.upNextLimit = 5 }
        let reread = FileSettingsStorage(fileURL: url).load()
        #expect(reread.settings.upNextLimit == 5)
        #expect(reread.preservedAt == nil)
    }
}

@Suite struct PanelRulesTests {
    let now = Date(timeIntervalSince1970: 1_700_000_000)

    func item(_ priority: Priority, lastNudged minutesAgo: Double?, created: Double = 60) -> PsstItem {
        var i = PsstItem(title: "x", priority: priority, createdAt: now.addingTimeInterval(-created * 60))
        if let minutesAgo { i.lastNudgedAt = now.addingTimeInterval(-minutesAgo * 60) }
        return i
    }

    @Test func theCountdownFollowsTheSoonestNudge() throws {
        let alert = item(.alert, lastNudged: 10)    // due in 20 min
        let urgent = item(.urgent, lastNudged: 4)   // due in 6 min
        let normal = item(.normal, lastNudged: nil)
        let c = try #require(Countdown.next(items: [alert, urgent, normal], settings: NudgeSettings(), now: now))
        #expect(c.itemID == urgent.id)
        #expect(c.secondsLeft == 360)
        #expect(abs(c.fractionRemaining - 0.6) < 0.0001)
        #expect(c.text == "Next nudge in 6 min")
        #expect(c.litDots(of: 10) == 6)
    }

    @Test func noCountdownWithoutSomethingThatNudges() {
        var snoozed = item(.urgent, lastNudged: 1)
        snoozed.snoozedUntil = now.addingTimeInterval(600)
        #expect(Countdown.next(items: [item(.normal, lastNudged: nil), snoozed], settings: NudgeSettings(), now: now) == nil)
    }

    @Test func countdownText() {
        let id = UUID()
        func text(_ s: TimeInterval) -> String {
            Countdown(itemID: id, due: now, fractionRemaining: 0, secondsLeft: s).text
        }
        #expect(text(0) == "Next nudge now")
        #expect(text(30) == "Next nudge in under a minute")
        #expect(text(61) == "Next nudge in 2 min")
        #expect(text(3600) == "Next nudge in 1 h")
        #expect(text(5400) == "Next nudge in 1 h 30 min")
    }

    @Test func upNextShowsTheLimitPlusAnythingWaiting() {
        var rows = (0..<6).map { _ in item(.normal, lastNudged: nil) }
        rows[5].priority = .alert
        rows[5].awaitingAcknowledgement = true
        rows[5].lastNudgedAt = now
        let split = UpNext.split(rows, limit: 3, expanded: false)
        #expect(split.shown.map(\.id) == [rows[0].id, rows[1].id, rows[2].id, rows[5].id])
        #expect(split.hidden == 2)

        #expect(UpNext.split(rows, limit: 0, expanded: false).hidden == 0)
        #expect(UpNext.split(rows, limit: 3, expanded: true).shown.count == 6)
        #expect(UpNext.split(Array(rows.prefix(3)), limit: 3, expanded: false).hidden == 0)
    }
}

@MainActor
@Suite final class QuietEngineTests {
    var current = Date(timeIntervalSince1970: 1_700_000_000)

    struct Present: IdleSource {
        func sample() -> PresenceSample? { PresenceSample(screenLocked: false, idleSeconds: 0) }
    }

    @Test func duringQuietHoursAlertsWaitAndUrgentsComeSilently() throws {
        let store = try ItemStore(storage: InMemoryItemStorage(), now: { [unowned self] in self.current })
        let alert = try #require(store.add(title: "a", priority: .alert))
        let urgent = try #require(store.add(title: "u", priority: .urgent))
        let engine = NudgeEngine(store: store, idleSource: Present())
        var quiet = true
        engine.isQuiet = { quiet }

        current = current.addingTimeInterval(30 * 60)
        let run = engine.run()
        #expect(run.quiet)
        #expect(run.nudges.map(\.itemID) == [urgent.id])
        #expect(run.nudges.first?.uncounted == true)
        #expect(run.plan.sound == nil, "silent")
        #expect(run.held.contains(alert.id))
        #expect(store.item(id: alert.id)?.lastNudgedAt == nil, "the Alert is untouched")

        quiet = false
        let after = engine.run()
        #expect(after.nudges.map(\.itemID).contains(alert.id), "delivered once when quiet ends")
        #expect(after.nudges.first(where: { $0.itemID == alert.id })?.uncounted == true)
        #expect(after.plan.sound != nil)
    }
}
