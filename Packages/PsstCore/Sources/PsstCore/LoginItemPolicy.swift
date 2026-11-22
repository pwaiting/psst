import Foundation

/// The state of the "launch at login" registration, as the app layer reads it
/// from `SMAppService.mainApp.status` (mirrored here so the rules can be tested).
public enum LoginItemStatus: Equatable, Sendable {
    /// Registered and approved: Psst starts at login.
    case enabled
    /// Registered, but the user hasn't approved it in System Settings yet.
    case requiresApproval
    /// Not registered (the user turned it off, or it never was on).
    case notRegistered
    /// macOS has no record of the app at all. Seen before the first
    /// registration on a fresh app, and equivalent to "off".
    case notFound

    /// Whether the menu toggle shows a check mark. A registration that still
    /// needs approval counts as on (the user asked for it), with a separate hint.
    public var isOn: Bool {
        switch self {
        case .enabled, .requiresApproval: true
        case .notRegistered, .notFound: false
        }
    }
}

/// What to do about the login item when Psst launches.
public enum LoginItemLaunchAction: Equatable, Sendable {
    /// Register, and remember that the choice was made.
    case registerAndRemember
    /// Leave it alone, for this reason (for the log).
    case leaveAlone(LoginItemLeaveReason)
}

public enum LoginItemLeaveReason: Equatable, Sendable {
    /// A choice was already made, by default or by the user. Never second-guessed:
    /// if the user turned it off, in the menu or in System Settings, it stays off.
    case alreadyDecided
    /// A debug build runs from `build/`; a login item there would point at a stale
    /// dev build. The menu toggle still works.
    case debugBuild
}

/// What the menu toggle should do when clicked.
public enum LoginItemToggleAction: Equatable, Sendable {
    case register
    case unregister
}

/// The rules for "launch at login": on by default, once, and never re-enabled
/// behind the user's back.
public enum LoginItemPolicy {
    /// - Parameters:
    ///   - hasStoredDecision: whether Psst has already applied the default (or
    ///     the user has used the toggle).
    ///   - isDebugBuild: whether this is a DEBUG build.
    public static func launchAction(hasStoredDecision: Bool, isDebugBuild: Bool) -> LoginItemLaunchAction {
        if isDebugBuild { return .leaveAlone(.debugBuild) }
        if hasStoredDecision { return .leaveAlone(.alreadyDecided) }
        return .registerAndRemember
    }

    /// Clicking the toggle: off becomes on, anything on (including one awaiting
    /// approval) becomes off.
    public static func toggleAction(for status: LoginItemStatus) -> LoginItemToggleAction {
        status.isOn ? .unregister : .register
    }
}
