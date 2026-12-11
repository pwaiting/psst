import AppKit
import PsstCore
import ServiceManagement

/// "Launch at Login" through `SMAppService.mainApp`. The rules (on by default,
/// once, never re-enabled behind the user's back, DEBUG builds don't register)
/// are `LoginItemPolicy` in PsstCore; this only calls the system and logs.
@MainActor
@Observable
final class LaunchAtLogin {
    private(set) var status: LoginItemStatus = .notFound
    /// The last register/unregister error, for the bell menu.
    private(set) var lastError: String?

    /// Set once the default has been applied or the user has used the toggle.
    @ObservationIgnored private static let decidedKey = "PsstLaunchAtLoginDecided"
    @ObservationIgnored private var menuObserver: NSObjectProtocol?

    /// Applies the launch rule, then keeps the status fresh for the menu.
    func start() {
        #if DEBUG
        let isDebugBuild = true
        #else
        let isDebugBuild = false
        #endif
        let decided = UserDefaults.standard.bool(forKey: Self.decidedKey)
        let before = Self.readStatus()
        let action = LoginItemPolicy.launchAction(hasStoredDecision: decided, isDebugBuild: isDebugBuild)
        PsstLog.lifecycle.notice("launch at login at launch: status=\(String(describing: before), privacy: .public) decided=\(decided, privacy: .public) debug=\(isDebugBuild, privacy: .public) action=\(String(describing: action), privacy: .public)")
        if action == .registerAndRemember {
            register()
            UserDefaults.standard.set(true, forKey: Self.decidedKey)
        }
        refresh()

        // The user can change it in System Settings at any time; the menu
        // follows the live status.
        menuObserver = NotificationCenter.default.addObserver(
            forName: NSMenu.didBeginTrackingNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    /// The menu toggle. Using it counts as a decision, so the default is never
    /// applied again.
    func toggle() {
        UserDefaults.standard.set(true, forKey: Self.decidedKey)
        switch LoginItemPolicy.toggleAction(for: Self.readStatus()) {
        case .register: register()
        case .unregister: unregister()
        }
        refresh()
    }

    func refresh() {
        let new = Self.readStatus()
        guard new != status else { return }
        status = new
        PsstLog.lifecycle.notice("launch at login status: \(String(describing: new), privacy: .public)")
    }

    /// System Settings > General > Login Items.
    func openSystemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    /// The bell menu line, if something needs the user.
    var problemMessage: String? {
        if status == .requiresApproval {
            return "Psst needs your OK in System Settings > Login Items to start at login."
        }
        if let lastError {
            return "Launch at Login didn't work: \(lastError)"
        }
        return nil
    }

    private func register() {
        let before = Self.readStatus()
        do {
            try SMAppService.mainApp.register()
            lastError = nil
            PsstLog.lifecycle.notice("register ok: \(String(describing: before), privacy: .public) -> \(String(describing: Self.readStatus()), privacy: .public)")
        } catch {
            lastError = error.localizedDescription
            PsstLog.lifecycle.notice("register failed (status \(String(describing: before), privacy: .public)): \(error.localizedDescription, privacy: .public)")
        }
    }

    private func unregister() {
        let before = Self.readStatus()
        do {
            try SMAppService.mainApp.unregister()
            lastError = nil
            PsstLog.lifecycle.notice("unregister ok: \(String(describing: before), privacy: .public) -> \(String(describing: Self.readStatus()), privacy: .public)")
        } catch {
            lastError = error.localizedDescription
            PsstLog.lifecycle.notice("unregister failed (status \(String(describing: before), privacy: .public)): \(error.localizedDescription, privacy: .public)")
        }
    }

    private static func readStatus() -> LoginItemStatus {
        switch SMAppService.mainApp.status {
        case .enabled: return .enabled
        case .requiresApproval: return .requiresApproval
        case .notRegistered: return .notRegistered
        case .notFound: return .notFound
        @unknown default: return .notFound
        }
    }
}
