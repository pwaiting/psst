import AppKit
import PsstCore
import UserNotifications

/// macOS notifications: Psst's secondary channel. The panel slide-in and the
/// sound are the real nudge; a banner is a backup for when the panel is behind
/// something or on another screen.
///
/// - Permission is asked once, when the first Alert or Urgent item is captured
///   (`NotificationRules.shouldAskPermission`), never at launch.
/// - Banners are silent (Psst plays its own sound) and have no buttons.
/// - One banner per item, keyed by the item, so a repeat replaces the previous
///   banner instead of stacking. A burst becomes one summary banner.
/// - Done, Snooze, Got it, Drop or a priority change takes the item's banner
///   down (`NotificationRules.bannersToRemove`), checked after every save.
/// - Clicking a banner brings the panel forward.
/// - Denied: nothing else changes, and the bell menu says notifications are off
///   with a button to System Settings (a denial can't be asked again).
@MainActor
@Observable
final class NotificationService {
    enum Permission: String {
        /// Not read yet.
        case unknown
        /// macOS hasn't asked the user yet.
        case notAsked
        case allowed
        case denied
    }

    private(set) var permission: Permission = .unknown
    /// From Settings (milestone 7): banners say only the priority, not the text.
    var hideText = false
    /// Hide the text for now even if Settings doesn't (M12: in a busy
    /// calendar event, when the screen may be shared).
    @ObservationIgnored var hideTextNow: @MainActor () -> Bool = { false }

    @ObservationIgnored private let center = UNUserNotificationCenter.current()
    @ObservationIgnored private let clickHandler = NotificationClickHandler()
    @ObservationIgnored private var askedThisLaunch = false
    @ObservationIgnored private var postedItems: Set<PsstItem.ID> = []
    @ObservationIgnored private var postedSummary = false
    @ObservationIgnored private var menuObserver: NSObjectProtocol?

    /// Call once at launch. `onClick` runs on the main thread when the user
    /// clicks a Psst banner.
    func start(onClick: @escaping @MainActor () -> Void) {
        clickHandler.onClick = onClick
        center.delegate = clickHandler
        refresh()
        // The user may change the setting in System Settings at any time, so
        // read it again whenever a menu opens (the bell menu shows it).
        menuObserver = NotificationCenter.default.addObserver(
            forName: NSMenu.didBeginTrackingNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    /// Asks for permission if this priority calls for it and macOS hasn't asked
    /// yet. Safe to call on every capture: it asks at most once per launch, and
    /// macOS itself only ever shows the prompt once.
    func askPermissionIfNeeded(for priority: Priority) {
        guard NotificationRules.shouldAskPermission(for: priority), !askedThisLaunch else { return }
        askedThisLaunch = true
        center.getNotificationSettings { [weak self] settings in
            let status = settings.authorizationStatus
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    guard status == .notDetermined else {
                        self.apply(status, reason: "ask skipped, already decided")
                        return
                    }
                    self.requestAuthorization()
                }
            }
        }
    }

    private func requestAuthorization() {
        PsstLog.alert.notice("notifications: asking for permission")
        center.requestAuthorization(options: [.alert]) { [weak self] granted, error in
            if let error {
                PsstLog.alert.notice("notifications: permission request failed: \(error.localizedDescription, privacy: .public)")
            } else {
                PsstLog.alert.notice("notifications: permission granted=\(granted, privacy: .public)")
            }
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.refresh() }
            }
        }
    }

    /// Reads the permission again (at launch and whenever a menu opens).
    func refresh() {
        center.getNotificationSettings { [weak self] settings in
            let status = settings.authorizationStatus
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.apply(status, reason: "refresh") }
            }
        }
    }

    private func apply(_ status: UNAuthorizationStatus, reason: String) {
        let new: Permission
        switch status {
        case .authorized, .provisional: new = .allowed
        case .denied: new = .denied
        case .notDetermined: new = .notAsked
        default: new = .allowed
        }
        guard new != permission else { return }
        permission = new
        PsstLog.alert.notice("notifications: permission \(new.rawValue, privacy: .public) (\(reason, privacy: .public))")
    }

    // MARK: - Posting

    /// Posts the plan's banners. Item text comes from the store at this moment;
    /// it is never logged.
    func post(_ drafts: [NotificationDraft], items: [PsstItem]) {
        guard !drafts.isEmpty, permission != .denied else { return }
        for draft in drafts {
            guard let text = NotificationRules.text(for: draft, items: items, hideText: hideText || hideTextNow()) else { continue }
            let content = UNMutableNotificationContent()
            content.title = text.title
            content.body = text.body
            // No sound: Psst has already played its own.
            let request = UNNotificationRequest(identifier: draft.identifier, content: content, trigger: nil)
            center.add(request) { error in
                if let error {
                    PsstLog.alert.notice("notifications: post failed: \(error.localizedDescription, privacy: .public)")
                }
            }
            switch draft {
            case .item(let id): postedItems.insert(id)
            case .summary: postedSummary = true
            }
        }
        PsstLog.alert.notice("notifications: posted \(drafts.count)")
    }

    /// Takes down banners whose item has been answered. Call after every save.
    func removeAnswered(items: [PsstItem], now: Date) {
        let remove = NotificationRules.bannersToRemove(posted: postedItems, items: items, now: now)
        var identifiers = remove.map { NotificationDraft.item($0).identifier }
        postedItems.subtract(remove)
        if postedSummary, !items.contains(where: { NotificationRules.keepsBanner(for: $0, now: now) }) {
            identifiers.append(NotificationDraft.summary(count: 0).identifier)
            postedSummary = false
        }
        guard !identifiers.isEmpty else { return }
        center.removeDeliveredNotifications(withIdentifiers: identifiers)
    }

    // MARK: - Menu

    /// The bell menu line, or nil when notifications are fine (or not asked yet).
    var problemMessage: String? {
        permission == .denied ? "Notifications are off. Psst still shows its panel." : nil
    }

    /// System Settings > Notifications, the only way back after a denial.
    func openSystemSettings() {
        let urls = [
            "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=com.pwaiting.Psst",
            "x-apple.systempreferences:com.apple.Notifications-Settings.extension",
        ]
        for string in urls {
            if let url = URL(string: string), NSWorkspace.shared.open(url) { return }
        }
        PsstLog.alert.notice("notifications: could not open System Settings")
    }
}

/// The notification center's delegate. Kept apart from the main-actor service
/// because the delegate's callbacks are not main-actor isolated.
final class NotificationClickHandler: NSObject, UNUserNotificationCenterDelegate {
    var onClick: (@MainActor () -> Void)?

    /// Show banners even while Psst is the active app.
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list])
    }

    /// A click on a banner brings the panel forward.
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let handler = onClick
        DispatchQueue.main.async {
            MainActor.assumeIsolated { handler?() }
        }
        completionHandler()
    }
}
