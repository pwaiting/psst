import CoreGraphics
import Foundation
import PsstCore

/// Reads presence from the Mac. No permission is needed for either read.
///
/// - Idle time: seconds since the last keyboard or mouse input
///   (`CGEventSource`).
/// - Locked screen: `CGSessionCopyCurrentDictionary` gains
///   `CGSSessionScreenIsLocked` while the screen is locked (verified in the
///   step 0 spike). The key is undocumented, so a missing key means "not locked"
///   and idle time has to cover that case. A session that isn't on the console
///   (fast user switching) counts as away too.
///
/// Fails open: if the idle time can't be read, it returns nil, which the engine
/// treats as "the user is present". A missed nudge is the worse failure.
struct SystemIdleSource: IdleSource {
    func sample() -> PresenceSample? {
        // Event type ~0 is kCGAnyInputEventType: any keyboard, mouse or tablet input.
        guard let anyInput = CGEventType(rawValue: ~0) else { return nil }
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)
        guard idle.isFinite, idle >= 0 else { return nil }
        return PresenceSample(screenLocked: Self.screenIsLockedOrAway(), idleSeconds: idle)
    }

    private static func screenIsLockedOrAway() -> Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        let locked = (session["CGSSessionScreenIsLocked"] as? NSNumber)?.boolValue ?? false
        // Key absent counts as "on the console".
        let onConsole = (session["kCGSSessionOnConsoleKey"] as? NSNumber)?.boolValue ?? true
        return locked || !onConsole
    }
}
