import AppKit
import PsstCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// For Shortcuts actions, which run inside the app but outside any view.
    /// Set once launching has finished.
    private(set) static var shared: AppDelegate?

    let store: ItemStore
    let quickCapture: QuickCapture
    let captureHotkey = CaptureHotkey()
    let notifications = NotificationService()
    let launchAtLogin = LaunchAtLogin()
    let settingsStore: SettingsStore
    let sound = NudgeSound()
    private var settingsWindow: SettingsWindowController?
    /// Created once launching has finished, not in `init`: a window created
    /// before the app is up can pick up the wrong (light) appearance.
    private(set) var panelController: PanelController?
    private(set) var captureController: CaptureController?
    private var startupError: Error?
    /// Shipped timings, or the DEBUG-only `defaults` override.
    private let timings = NudgeTimings.load()
    private var nudgeCoordinator: NudgeCoordinator?
    private(set) var remindersBridge: RemindersBridge?
    let calendarHold = CalendarHoldSource()
    /// The menu-bar bell's symbol (rings on a nudge, dot while unanswered).
    let bell = BellIcon()
    private var widgetWriter: WidgetSnapshotWriter?

    override init() {
        // DEBUG builds may run the item clock off the real time (zero otherwise).
        let offset = timings.clockOffset
        let settings = SettingsStore(storage: Self.makeSettingsStorage())
        settingsStore = settings
        let nudgeSettings = timings.nudgeSettings(for: settings.settings)
        do {
            let url = try FileItemStorage.defaultFileURL()
            store = try ItemStore(
                storage: FileItemStorage(fileURL: url),
                settings: nudgeSettings,
                now: { Date().addingTimeInterval(offset) }
            )
        } catch {
            // The app quits right after launch (see below), so this empty
            // placeholder is never used to capture anything.
            startupError = error
            store = try! ItemStore(storage: InMemoryItemStorage(), settings: nudgeSettings)
        }
        quickCapture = QuickCapture(store: store, draftStorage: Self.makeDraftStorage())
        super.init()
    }

    /// `settings.json` beside the data file; in memory only if the folder
    /// can't be found (logged).
    private static func makeSettingsStorage() -> SettingsStorage {
        do {
            return FileSettingsStorage(fileURL: try FileSettingsStorage.defaultFileURL())
        } catch {
            PsstLog.panel.notice("settings file unavailable, keeping settings in memory only: \(error.localizedDescription, privacy: .public)")
            return InMemorySettingsStorage()
        }
    }

    /// Opens (or brings forward) the Settings window.
    func showSettings() {
        if settingsWindow == nil {
            settingsWindow = SettingsWindowController(settings: settingsStore, sound: sound, reminders: remindersBridge, calendar: calendarHold)
        }
        settingsWindow?.show()
    }

    /// Applies a Settings change everywhere it matters.
    private func apply(_ settings: AppSettings) {
        store.settings = timings.nudgeSettings(for: settings)
        notifications.hideText = settings.hideNotificationText
        nudgeCoordinator?.settingsChanged()
        remindersBridge?.setEnabled(settings.remindersInbox)
        calendarHold.setEnabled(settings.calendarHold)
        widgetWriter?.update()
        PsstLog.panel.notice("settings applied: alert=\(settings.alertIntervalMinutes)min urgent=\(settings.urgentIntervalMinutes)min quiet=\(settings.quietHours.enabled, privacy: .public) countdown=\(settings.countdownStyle.rawValue, privacy: .public) upNext=\(settings.upNextLimit) celebration=\(settings.celebration, privacy: .public) hideText=\(settings.hideNotificationText, privacy: .public)")
    }

    /// The kept-draft file lives beside the data file. If its folder can't be
    /// found, the draft is kept in memory only (still better than nothing) and
    /// that is logged.
    private static func makeDraftStorage() -> DraftStorage {
        do {
            return FileDraftStorage(
                fileURL: try FileDraftStorage.defaultFileURL(),
                legacyFileURL: try FileDraftStorage.defaultLegacyFileURL()
            )
        } catch {
            PsstLog.capture.notice("draft file unavailable, keeping the draft in memory only: \(error.localizedDescription, privacy: .public)")
            return InMemoryDraftStorage()
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let startupError {
            showStartupFailure(startupError)
            NSApp.terminate(nil)
            return
        }
        Self.shared = self
        EditFocus.startTracking()
        FloatingPanel.startTrackingKeyTriggers()
        let controller = PanelController(store: store, settings: settingsStore, sound: sound)
        panelController = controller
        captureController = CaptureController(capture: quickCapture, store: store) { [weak controller, weak self] priority in
            // The first Alert or Urgent capture is when notification permission
            // is asked for, never at launch.
            self?.notifications.askPermissionIfNeeded(for: priority)
            // Same as before quick capture existed: Normal shows the panel
            // without taking focus; Alert and Urgent slide it in.
            if priority == .normal {
                controller?.show()
            } else {
                controller?.slideIn()
            }
        }
        captureHotkey.install { [weak self] in
            self?.captureController?.open(source: "hotkey")
        }
        reportDraftLoadOutcome()
        reportLoadOutcome()
        // Always show the panel on launch: the menu bar icon can end up hidden
        // behind the notch, so the panel must be reachable without it.
        controller.show()

        notifications.start { [weak controller] in
            PsstLog.alert.notice("notification clicked: bringing the panel forward")
            controller?.bringToFront()
        }
        launchAtLogin.start()

        // Last, so an overdue item gets its one nudge on top of a panel that is
        // already up. Decisions live in PsstCore; this just runs them.
        let engine = NudgeEngine(store: store, idleSource: SystemIdleSource(), policy: timings.presence)
        engine.isQuiet = { [weak self] in
            guard let self else { return false }
            if self.settingsStore.settings.quietHours.contains(self.store.currentDate()) { return true }
            // In a busy calendar event: the same treatment as quiet hours.
            return self.calendarHold.isBusy()
        }
        calendarHold.setEnabled(settingsStore.settings.calendarHold)
        notifications.hideTextNow = { [weak self] in self?.calendarHold.isBusy() ?? false }
        sound.soundName = { [weak self] cue in
            (self?.settingsStore.settings ?? AppSettings()).soundName(for: cue)
        }
        notifications.hideText = settingsStore.settings.hideNotificationText
        settingsStore.observe { [weak self] new in self?.apply(new) }
        if let preserved = settingsStore.preservedUnreadableFile {
            PsstLog.panel.notice("settings file was unreadable; kept at \(preserved.path, privacy: .public), using defaults")
        }
        let coordinator = NudgeCoordinator(store: store, engine: engine, panel: controller, notifications: notifications, sound: sound)
        nudgeCoordinator = coordinator
        bell.start(store: store)
        coordinator.onRing = { [weak self] escalated in self?.bell.ring(escalated: escalated) }
        coordinator.start()

        let reminders = RemindersBridge(store: store)
        reminders.onImported = { [weak self] _ in self?.showAfterOutsideCapture(.normal) }
        remindersBridge = reminders
        reminders.setEnabled(settingsStore.settings.remindersInbox)

        let widget = WidgetSnapshotWriter(store: store) { [weak self] in
            guard let self else { return false }
            return self.settingsStore.settings.hideNotificationText || self.calendarHold.isBusy()
        }
        widgetWriter = widget
        widget.start()
    }

    // MARK: - From outside (M11): psst:// links, Shortcuts, Reminders

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            // Never log the link itself: it carries item text.
            guard let command = PsstCommand.parse(url) else {
                PsstLog.lifecycle.notice("psst link not understood (\(url.absoluteString.utf16.count) chars)")
                continue
            }
            handle(command)
        }
    }

    private func handle(_ command: PsstCommand) {
        switch command {
        case .add(let text, let priority, let readDates):
            captureFromOutside(text, priority: priority, readDates: readDates, source: "link")
        case .openCapture(let text):
            if let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                // Never replace a kept draft: add the new text after it.
                let kept = quickCapture.draft.text
                let blank = kept.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                quickCapture.setText(blank ? text : kept + "\n" + text)
            }
            captureController?.open(source: "link")
        case .show:
            PsstLog.lifecycle.notice("psst link: show")
            panelController?.bringToFront()
        }
    }

    /// Adds an item from a link or a Shortcut, then shows it the way a capture
    /// from the box would. Returns nil if there was nothing to add or the store
    /// refused it.
    @discardableResult
    func captureFromOutside(_ text: String, priority: Priority?, readDates: Bool, source: String) -> PsstItem? {
        guard let item = store.capture(text, priority: priority, readDates: readDates) else {
            PsstLog.lifecycle.notice("capture from \(source, privacy: .public) refused (\(text.utf16.count) chars)")
            return nil
        }
        PsstLog.lifecycle.notice("captured from \(source, privacy: .public): chars=\(item.title.utf16.count) priority=\(item.priority.rawValue, privacy: .public) due=\(item.dueAt != nil, privacy: .public) saved=\(self.store.lastSaveError == nil, privacy: .public)")
        showAfterOutsideCapture(item.priority)
        return item
    }

    private func showAfterOutsideCapture(_ priority: Priority) {
        notifications.askPermissionIfNeeded(for: priority)
        if priority == .normal {
            panelController?.show()
        } else {
            panelController?.slideIn()
        }
    }

    /// Psst is launched again while already running (Spotlight, Finder, Dock).
    /// Bring the panel forward so the user always has a way back to it.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        panelController?.bringToFront()
        return true
    }

    /// Closing the panel hides it. Quitting is done from the menu bar menu.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    // MARK: - Startup problems

    private func showStartupFailure(_ error: Error) {
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = "Psst can't open its data"
        alert.informativeText = """
            Psst quit without changing anything, so nothing you captured has been lost.

            \(error.localizedDescription)
            """
        alert.runModal()
    }

    /// An unreadable draft file was set aside, not overwritten. Logged without
    /// any of its content.
    private func reportDraftLoadOutcome() {
        guard case .unreadable(let preserved) = quickCapture.draftLoadOutcome else { return }
        if let preserved {
            PsstLog.capture.notice("draft file was unreadable; kept, not deleted, at \(preserved.path, privacy: .public)")
        } else {
            PsstLog.capture.notice("draft file was unreadable and could not be moved aside; it is left untouched and new drafts won't be saved until that is fixed")
        }
    }

    private func reportLoadOutcome() {
        let preserved: URL
        let message: String
        switch store.loadOutcome {
        case .fresh, .loaded:
            return
        case .recoveredFromBackup(let url):
            preserved = url
            message = "Psst couldn't read its data file, so it restored your items from the most recent backup. Anything captured since that backup may be missing."
        case .startedEmpty(let url):
            preserved = url
            message = "Psst couldn't read its data file and there was no usable backup, so it started empty."
        }

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Psst had a problem with its data"
        alert.informativeText = "\(message)\n\nThe unreadable file was kept, not deleted:\n\(preserved.path)"
        alert.addButton(withTitle: "Show in Finder")
        alert.addButton(withTitle: "OK")
        if alert.runModal() == .alertFirstButtonReturn {
            NSWorkspace.shared.activateFileViewerSelecting([preserved])
        }
    }
}
