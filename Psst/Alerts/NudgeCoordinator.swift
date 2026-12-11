import AppKit
import PsstCore

/// Keeps the nudge engine running: owns the timer and the system events, calls
/// `NudgeEngine.run()` and carries out the plan it returns. Thin on purpose.
/// Every decision (due, held, counted, loud) lives in PsstCore and is tested
/// there.
///
/// One **wall-clock** timer is armed from `engine.nextWake()`. A wall-clock
/// timer (not a monotonic `Timer`) keeps counting while the Mac sleeps, so it
/// fires on waking if its time passed. The engine runs on: launch, the timer,
/// wake, unlock, a clock or time zone change, a day change and a 60-second
/// heartbeat. A successful save only re-arms the timer (it never processes), so
/// there is no recursion.
@MainActor
final class NudgeCoordinator {
    enum Trigger: String {
        case launch, timer, heartbeat, wake, screensWake, unlock, clockChange, timeZoneChange, dayChange, settingsChange
    }

    static let heartbeatInterval: TimeInterval = 60
    /// A timer that fires this much later than planned is logged.
    private static let lateLogThreshold: TimeInterval = 3

    private let store: ItemStore
    private let engine: NudgeEngine
    private let panel: PanelController
    private let notifications: NotificationService
    private let sound: NudgeSound
    /// Rings the menu-bar bell; true when a nudge is an escalated Urgent.
    var onRing: (@MainActor (Bool) -> Void)?

    private var timer: DispatchSourceTimer?
    private var timerDue: Date?
    private var heartbeat: DispatchSourceTimer?
    private var observers: [(center: NotificationCenter, token: NSObjectProtocol)] = []
    private var isRunning = false
    private var started = false
    /// The held set last logged, so the 10-second presence poll doesn't repeat itself.
    private var loggedHeld: Set<PsstItem.ID> = []

    init(store: ItemStore, engine: NudgeEngine, panel: PanelController, notifications: NotificationService, sound: NudgeSound) {
        self.sound = sound
        self.store = store
        self.engine = engine
        self.panel = panel
        self.notifications = notifications
    }

    func start() {
        guard !started else { return }
        started = true

        observe(NSWorkspace.shared.notificationCenter, NSWorkspace.didWakeNotification, .wake)
        observe(NSWorkspace.shared.notificationCenter, NSWorkspace.screensDidWakeNotification, .screensWake)
        // Undocumented, so only an accelerator: the presence poll is what actually
        // notices the user coming back.
        observe(DistributedNotificationCenter.default(), Notification.Name("com.apple.screenIsUnlocked"), .unlock)
        observe(NotificationCenter.default, .NSSystemClockDidChange, .clockChange)
        observe(NotificationCenter.default, .NSSystemTimeZoneDidChange, .timeZoneChange)
        observe(NotificationCenter.default, .NSCalendarDayChanged, .dayChange)

        // Re-arm (never process) after every successful save: a capture, Done,
        // snooze or priority change moves the next due time.
        store.observeSaves { [weak self] _ in
            guard let self else { return }
            // Done, Snooze, Got it or a priority change takes that banner down.
            self.notifications.removeAnswered(items: self.store.items, now: self.store.currentDate())
            guard !self.isRunning else { return }
            self.rearm()
        }

        startHeartbeat()
        run(.launch)
    }

    /// Settings changed (intervals, quiet hours): run once, which re-arms the
    /// timer for the new times.
    func settingsChanged() {
        run(.settingsChange)
    }

    // MARK: - Running

    private func run(_ trigger: Trigger) {
        guard !isRunning else { return }
        isRunning = true
        defer {
            isRunning = false
            rearm()
        }

        let result = engine.run()

        if !result.nudges.isEmpty {
            for nudge in result.nudges {
                PsstLog.alert.notice("nudge: item=\(nudge.itemID.uuidString, privacy: .public) priority=\(nudge.priority.rawValue, privacy: .public) intensity=\(String(describing: nudge.intensity), privacy: .public) promoted=\(nudge.promoted, privacy: .public) wasLate=\(nudge.wasLate, privacy: .public) uncounted=\(nudge.uncounted, privacy: .public)")
            }
            let plan = result.plan
            PsstLog.alert.notice("plan (\(trigger.rawValue, privacy: .public)): sound=\(String(describing: plan.sound), privacy: .public) showPanel=\(plan.showPanel, privacy: .public) notifications=\(plan.notifications.count) held=\(result.held.count) quiet=\(result.quiet, privacy: .public)")
            // Saved first (inside the engine), delivered after.
            if plan.showPanel { panel.nudge(nudged: result.nudges.map(\.itemID)) }
            if let cue = plan.sound { sound.play(cue) }
            let ringing = result.nudges.filter { $0.priority != .normal }
            if !ringing.isEmpty { onRing?(ringing.contains { $0.intensity == .escalated }) }
            // The secondary channel. Covers items that reached Psst without a
            // capture (and so without the permission prompt) too.
            if let first = result.nudges.first { notifications.askPermissionIfNeeded(for: first.priority) }
            notifications.post(plan.notifications, items: store.items)
        } else if trigger != .heartbeat && trigger != .timer {
            PsstLog.alert.notice("run (\(trigger.rawValue, privacy: .public)): nothing to deliver, held=\(result.held.count)")
        }
        logHoldChange(result, trigger: trigger)
        offerMorningReview(trigger)
    }

    /// The day this session last brought the morning review forward.
    private var morningShownDay: Date?

    /// The first time Psst runs or the Mac wakes on a new day with
    /// yesterday's items waiting, the panel comes forward (silently) showing the
    /// morning review. Once a day; the review itself stays until answered.
    private func offerMorningReview(_ trigger: Trigger) {
        guard trigger != .timer, store.morningReview() != nil else { return }
        let today = Calendar.current.startOfDay(for: store.currentDate())
        guard morningShownDay != today else { return }
        morningShownDay = today
        PsstLog.alert.notice("morning review waiting (\(trigger.rawValue, privacy: .public)): showing the panel")
        panel.slideIn()
    }

    /// Logs when the held set changes, with the presence reading that caused it.
    private func logHoldChange(_ result: NudgeRun, trigger: Trigger) {
        guard result.held != loggedHeld else { return }
        defer { loggedHeld = result.held }
        if result.held.isEmpty {
            PsstLog.alert.notice("hold released (\(trigger.rawValue, privacy: .public)): the user is back")
        } else if let sample = result.sample {
            PsstLog.alert.notice("holding \(result.held.count) item(s): locked=\(sample.screenLocked, privacy: .public) idle=\(sample.idleSeconds, format: .fixed(precision: 1))s")
        } else {
            PsstLog.alert.notice("holding \(result.held.count) item(s): presence unknown")
        }
    }

    // MARK: - Timer

    private func rearm() {
        timer?.cancel()
        timer = nil
        timerDue = nil

        let wake = engine.nextWake()
        let date: Date
        let kind: String
        switch wake {
        case .none:
            PsstLog.alert.notice("timer idle: nothing will be due until something changes")
            return
        case .at(let due):
            date = due
            kind = "due"
        case .poll(let at):
            date = at
            kind = "presence poll"
        }

        // Floor at a second so a due time that has already passed can't spin the
        // timer; the run that follows decides what to do about it.
        let delay = max(date.timeIntervalSince(store.currentDate()), 1)
        timerDue = store.currentDate().addingTimeInterval(delay)

        let source = DispatchSource.makeTimerSource(queue: .main)
        source.schedule(wallDeadline: .now() + delay, leeway: .milliseconds(200))
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.timerFired() }
        }
        timer = source
        source.resume()

        let held = engine.heldItemIDs.count
        PsstLog.alert.notice("timer armed: \(kind, privacy: .public) in \(delay, format: .fixed(precision: 1))s, active nudging items=\(self.nudgingItemCount), held=\(held)")
    }

    private var nudgingItemCount: Int {
        store.items.filter { $0.status == .active && $0.priority != .normal }.count
    }

    private func timerFired() {
        if let due = timerDue {
            let late = store.currentDate().timeIntervalSince(due)
            if late > Self.lateLogThreshold {
                PsstLog.alert.notice("timer fired \(late, format: .fixed(precision: 1))s late")
            }
        }
        run(.timer)
    }

    private func startHeartbeat() {
        let source = DispatchSource.makeTimerSource(queue: .main)
        source.schedule(
            wallDeadline: .now() + Self.heartbeatInterval,
            repeating: Self.heartbeatInterval,
            leeway: .seconds(1)
        )
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.run(.heartbeat) }
        }
        heartbeat = source
        source.resume()
    }

    // MARK: - System events

    private func observe(_ center: NotificationCenter, _ name: Notification.Name, _ trigger: Trigger) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.run(trigger) }
        }
        observers.append((center, token))
    }
}
