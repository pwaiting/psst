import Foundation

/// A `psst://` link (M11), for Raycast, Alfred, Stream Deck, Shortcuts or a
/// browser bookmark.
///
/// - `psst://add?text=call%20the%20dentist%20tomorrow&priority=alert`
///   (`priority` normal / alert / urgent is optional; `dates=no` saves the text
///   exactly as typed)
/// - `psst://capture` opens the capture box, `psst://capture?text=…` with text
///   in it
/// - `psst://show` brings the panel forward
public enum PsstCommand: Equatable, Sendable {
    case add(text: String, priority: Priority?, readDates: Bool)
    case openCapture(text: String?)
    case show

    /// Longest text a link may add (a link can come from anywhere).
    public static let maximumTextLength = 2000

    public static func parse(_ url: URL) -> PsstCommand? {
        guard url.scheme?.lowercased() == "psst" else { return nil }
        // psst://add?… puts "add" in the host; psst:add?… in the path.
        let verb = (url.host ?? url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))).lowercased()
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? {
            query.first { $0.name.lowercased() == name }?.value
        }
        switch verb {
        case "add":
            guard let raw = value("text") ?? value("title"),
                  !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  raw.count <= maximumTextLength else { return nil }
            let priority = value("priority").flatMap { Priority(rawValue: $0.lowercased()) }
            let dates = value("dates")?.lowercased()
            return .add(text: raw, priority: priority, readDates: !(dates == "no" || dates == "off" || dates == "false"))
        case "capture", "new":
            let text = value("text").flatMap { $0.count <= maximumTextLength ? $0 : nil }
            return .openCapture(text: text)
        case "show", "open", "":
            return .show
        default:
            return nil
        }
    }
}

/// A reminder from the Apple Reminders "Psst" list, as the app reads it from
/// EventKit (M11). Mirrored here so the import rules can be tested.
public struct IncomingReminder: Equatable, Sendable {
    /// EventKit's `calendarItemIdentifier`.
    public var id: String
    public var title: String
    /// EventKit priority: 0 none, 1 to 4 high, 5 medium, 6 to 9 low.
    public var priority: Int
    /// The reminder's due date and time, if it has a time.
    public var dueDate: Date?
    public var isCompleted: Bool

    public init(id: String, title: String, priority: Int = 0, dueDate: Date? = nil, isCompleted: Bool = false) {
        self.id = id
        self.title = title
        self.priority = priority
        self.dueDate = dueDate
        self.isCompleted = isCompleted
    }
}

/// The Reminders inbox rules: "Hey Siri, add call the dentist to my Psst list"
/// on an iPhone, Watch or in the car lands in Psst on the Mac.
///
/// - Each open reminder in the list becomes a Psst item (title; a high
///   priority is Urgent, medium is Alert; a due time is kept; dates in the text
///   are read like in the capture box), then the reminder is ticked off in
///   Reminders, so the list works as an inbox.
/// - Principle #1: the reminder is ticked off only after the item is on disk.
///   If Psst quits in between, the next pass finds the item by its source id
///   and only ticks the reminder off: never a duplicate, never a loss.
public enum ReminderInbox {
    public static let listName = "Psst"

    public static func sourceID(for reminder: IncomingReminder) -> String {
        "reminders:\(reminder.id)"
    }

    /// The priority Psst gives a reminder, or nil for "not chosen".
    public static func priority(for reminder: IncomingReminder) -> Priority? {
        switch reminder.priority {
        case 1...4: .urgent
        case 5: .alert
        default: nil
        }
    }

    /// Imports every open reminder into the store. Returns the ids of the
    /// reminders that are now safely in Psst (on disk) and may be ticked off.
    @MainActor
    public static func importReminders(_ reminders: [IncomingReminder], into store: ItemStore) -> [String] {
        var safe: [String] = []
        for reminder in reminders where !reminder.isCompleted {
            let text = reminder.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            let item = store.capture(
                text,
                priority: priority(for: reminder),
                dueAt: reminder.dueDate,
                sourceID: sourceID(for: reminder)
            )
            // Only once it has reached the disk.
            if item != nil, store.lastSaveError == nil {
                safe.append(reminder.id)
            }
        }
        return safe
    }
}
