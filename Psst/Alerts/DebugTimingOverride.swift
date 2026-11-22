import Foundation
import PsstCore

/// The nudge timings the app runs with.
///
/// In a release build these are always the shipped values (30 min Alert, 10 min
/// Urgent, 5 and 30 minute idle thresholds). In a DEBUG build they can be
/// shortened with `defaults` so the hand-test takes seconds, not hours. Settings
/// replaces this in milestone 7.
///
/// Keys (domain `com.pwaiting.Psst`, all in seconds, all optional):
/// - `PsstDebugAlertInterval`
/// - `PsstDebugUrgentInterval`
/// - `PsstDebugAlertIdleThreshold`
/// - `PsstDebugUrgentIdleThreshold`
///
/// Read once at launch, so relaunch Psst after changing them. Anything that is
/// not a positive, finite number is ignored (and logged).
struct NudgeTimings {
    var settings = NudgeSettings()
    var presence = PresencePolicy.standard
    /// Human-readable list of what was overridden; empty when nothing was.
    var overrides: [String] = []

    static let debugKeys = [
        "PsstDebugAlertInterval",
        "PsstDebugUrgentInterval",
        "PsstDebugAlertIdleThreshold",
        "PsstDebugUrgentIdleThreshold",
    ]

    static func load() -> NudgeTimings {
        var timings = NudgeTimings()
        #if DEBUG
        let defaults = UserDefaults.standard

        func seconds(_ key: String) -> TimeInterval? {
            guard defaults.object(forKey: key) != nil else { return nil }
            let value = defaults.double(forKey: key)
            guard value.isFinite, value > 0 else {
                PsstLog.alert.notice("debug override \(key, privacy: .public) ignored: not a positive number")
                return nil
            }
            return value
        }

        if let value = seconds("PsstDebugAlertInterval") {
            timings.settings.alertInterval = value
            timings.overrides.append("alertInterval=\(value)s")
        }
        if let value = seconds("PsstDebugUrgentInterval") {
            timings.settings.urgentInterval = value
            timings.overrides.append("urgentInterval=\(value)s")
        }
        if let value = seconds("PsstDebugAlertIdleThreshold") {
            timings.presence.alertIdleThreshold = value
            timings.overrides.append("alertIdleThreshold=\(value)s")
        }
        if let value = seconds("PsstDebugUrgentIdleThreshold") {
            timings.presence.urgentIdleThreshold = value
            timings.overrides.append("urgentIdleThreshold=\(value)s")
        }
        if timings.presence.urgentIdleThreshold < timings.presence.alertIdleThreshold {
            // The Urgent band would be empty or inverted. Say so rather than guess.
            PsstLog.alert.notice("debug override: urgent idle threshold is below the alert one; the uncounted band will never apply")
        }
        #endif

        if timings.overrides.isEmpty {
            PsstLog.alert.notice("nudge timings: shipped defaults (alert \(timings.settings.alertInterval, privacy: .public)s, urgent \(timings.settings.urgentInterval, privacy: .public)s, idle thresholds \(timings.presence.alertIdleThreshold, privacy: .public)s and \(timings.presence.urgentIdleThreshold, privacy: .public)s)")
        } else {
            PsstLog.alert.notice("DEBUG TIMING OVERRIDE IN EFFECT: \(timings.overrides.joined(separator: ", "), privacy: .public)")
        }
        return timings
    }
}
