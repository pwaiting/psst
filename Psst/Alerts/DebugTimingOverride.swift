import Foundation
import PsstCore

/// The nudge timings the app runs with.
///
/// In a release build these are always the shipped values (30 min Alert, 10 min
/// Urgent, idle bands at 5 and 30 minutes, 120 s late tolerance). In a DEBUG
/// build they can be shortened with `defaults` so the hand-test takes seconds,
/// not hours. Settings replaces this in milestone 7.
///
/// Keys (domain `com.pwaiting.Psst`, all in seconds, all optional):
/// - `PsstDebugAlertInterval`
/// - `PsstDebugUrgentInterval`
/// - `PsstDebugPresentThreshold`: idle up to this is counted (shipped 300)
/// - `PsstDebugAwayThreshold`: idle up to this is delivered uncounted, over it
///   is held (shipped 1800). The same two bands apply to Alert and Urgent.
/// - `PsstDebugLateTolerance`: a nudge later than this is "late" (shipped 120)
///
/// The old per-tier keys `PsstDebugAlertIdleThreshold` and
/// `PsstDebugUrgentIdleThreshold` are gone; if still set they are only noted in
/// the log.
///
/// Read once at launch, so relaunch Psst after changing them. Anything that is
/// not a positive, finite number is ignored (and logged).
struct NudgeTimings {
    var settings = NudgeSettings()
    var presence = PresencePolicy.standard
    /// DEBUG only (`PsstDebugClockOffset`, seconds, may be negative): Psst's
    /// item clock runs this far from the real time, so the morning review can
    /// be hand-tested without waiting for tomorrow. Zero in release builds.
    var clockOffset: TimeInterval = 0
    /// DEBUG overrides of the intervals, which win over Settings.
    var debugAlertInterval: TimeInterval?
    var debugUrgentInterval: TimeInterval?

    /// The nudge settings to run with: Settings' intervals on top of these
    /// timings, except where a DEBUG override is set.
    func nudgeSettings(for app: AppSettings) -> NudgeSettings {
        var result = app.nudgeSettings(base: settings)
        if let debugAlertInterval { result.alertInterval = debugAlertInterval }
        if let debugUrgentInterval { result.urgentInterval = debugUrgentInterval }
        return result
    }
    /// Human-readable list of what was overridden; empty when nothing was.
    var overrides: [String] = []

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
            timings.debugAlertInterval = value
            timings.overrides.append("alertInterval=\(value)s")
        }
        if let value = seconds("PsstDebugUrgentInterval") {
            timings.settings.urgentInterval = value
            timings.debugUrgentInterval = value
            timings.overrides.append("urgentInterval=\(value)s")
        }
        if let value = seconds("PsstDebugPresentThreshold") {
            timings.presence.presentThreshold = value
            timings.overrides.append("presentThreshold=\(value)s")
        }
        if let value = seconds("PsstDebugAwayThreshold") {
            timings.presence.awayThreshold = value
            timings.overrides.append("awayThreshold=\(value)s")
        }
        if let value = seconds("PsstDebugLateTolerance") {
            timings.settings.lateTolerance = value
            timings.overrides.append("lateTolerance=\(value)s")
        }
        if defaults.object(forKey: "PsstDebugClockOffset") != nil {
            let value = defaults.double(forKey: "PsstDebugClockOffset")
            if value.isFinite, value != 0 {
                timings.clockOffset = value
                timings.overrides.append("clockOffset=\(value)s")
            }
        }
        if timings.presence.awayThreshold < timings.presence.presentThreshold {
            // The middle band would be empty or inverted. Say so rather than guess.
            PsstLog.alert.notice("debug override: away threshold is below the present one; the uncounted band will never apply")
        }
        for old in ["PsstDebugAlertIdleThreshold", "PsstDebugUrgentIdleThreshold"]
        where defaults.object(forKey: old) != nil {
            PsstLog.alert.notice("old debug key \(old, privacy: .public) is ignored; use PsstDebugPresentThreshold and PsstDebugAwayThreshold, and delete it")
        }
        #endif

        if timings.overrides.isEmpty {
            PsstLog.alert.notice("nudge timings: shipped defaults (alert \(timings.settings.alertInterval, privacy: .public)s, urgent \(timings.settings.urgentInterval, privacy: .public)s, idle bands \(timings.presence.presentThreshold, privacy: .public)s and \(timings.presence.awayThreshold, privacy: .public)s, late tolerance \(timings.settings.lateTolerance, privacy: .public)s)")
        } else {
            PsstLog.alert.notice("DEBUG TIMING OVERRIDE IN EFFECT: \(timings.overrides.joined(separator: ", "), privacy: .public)")
        }
        return timings
    }
}
