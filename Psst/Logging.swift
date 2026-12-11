import OSLog

/// Loggers shared across the app. Subsystem `com.pwaiting.Psst`.
///
/// Log at `notice` or above: lower levels aren't persisted, so they can't be
/// read back after something goes wrong.
enum PsstLog {
    static let panel = Logger(subsystem: "com.pwaiting.Psst", category: "panel")

    /// Inline editing. Never logs item text.
    static let edit = Logger(subsystem: "com.pwaiting.Psst", category: "edit")

    /// Quick capture. Records lengths and priority only, never the text.
    static let capture = Logger(subsystem: "com.pwaiting.Psst", category: "capture")

    /// Nudges: timer, triggers, presence holds, delivery. Item ids and
    /// priorities only, never item text.
    static let alert = Logger(subsystem: "com.pwaiting.Psst", category: "alert")

    /// Launch at login: the policy decision, the status, and every register or
    /// unregister result or error.
    static let lifecycle = Logger(subsystem: "com.pwaiting.Psst", category: "lifecycle")
}
