import OSLog

/// Loggers shared across the app. Subsystem `com.pwaiting.Psst`.
///
/// Log at `notice` or above: lower levels aren't persisted, so they can't be
/// read back after something goes wrong.
enum PsstLog {
    static let panel = Logger(subsystem: "com.pwaiting.Psst", category: "panel")

    /// Inline editing. TEMPORARY DIAGNOSTIC: entries include a short excerpt of
    /// the item's text while the multi-line edit bug is being chased. Remove the
    /// excerpts once editing has been confirmed reliable.
    static let edit = Logger(subsystem: "com.pwaiting.Psst", category: "edit")

    /// Quick capture. Records lengths and priority only, never the text.
    static let capture = Logger(subsystem: "com.pwaiting.Psst", category: "capture")
}
