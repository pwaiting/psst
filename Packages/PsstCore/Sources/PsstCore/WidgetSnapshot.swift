import Foundation

/// What the desktop widget shows (M12). The app writes it to `widget.json`
/// beside `items.json` after every change and every nudge pass; the widget only
/// reads it, so the app stays the only writer of the data file. It holds no
/// more than the widget shows, and no item text when banners hide it.
public struct WidgetSnapshot: Codable, Equatable, Sendable {
    public struct Row: Codable, Equatable, Sendable {
        public var title: String
        public var firstStep: String?
        public var priority: Priority
        /// Has an unanswered nudge (the pulsing border in the panel).
        public var waiting: Bool

        public init(title: String, firstStep: String? = nil, priority: Priority, waiting: Bool = false) {
            self.title = title
            self.firstStep = firstStep
            self.priority = priority
            self.waiting = waiting
        }
    }

    public static let fileName = "widget.json"
    /// The largest widget shows this many rows.
    public static let rowLimit = 5

    public var generatedAt: Date
    public var rows: [Row]
    /// Everything on the panel now (the widget may show fewer rows).
    public var total: Int
    public var doneToday: Int
    public var textHidden: Bool
    /// The soonest a snoozed or due item comes back, so the widget can refresh
    /// then without the app running.
    public var refreshAt: Date?

    public init(generatedAt: Date, rows: [Row], total: Int, doneToday: Int, textHidden: Bool, refreshAt: Date?) {
        self.generatedAt = generatedAt
        self.rows = rows
        self.total = total
        self.doneToday = doneToday
        self.textHidden = textHidden
        self.refreshAt = refreshAt
    }

    /// Builds the snapshot. `visible` is the panel's order (focus item first);
    /// `all` is every item, to find the next one coming back.
    public static func make(visible: [PsstItem], all: [PsstItem], doneToday: Int, hideText: Bool, now: Date) -> WidgetSnapshot {
        let rows = visible.prefix(rowLimit).map { item in
            Row(
                title: hideText ? placeholder(for: item.priority) : item.title,
                firstStep: hideText ? nil : item.firstStep,
                priority: item.priority,
                waiting: item.showsAwaitingMark
            )
        }
        let refreshAt = all
            .filter(\.isActive)
            .compactMap { $0.returnsAt(now: now) }
            .filter { $0 > now }
            .min()
        return WidgetSnapshot(
            generatedAt: now, rows: Array(rows), total: visible.count,
            doneToday: doneToday, textHidden: hideText, refreshAt: refreshAt
        )
    }

    public static func placeholder(for priority: Priority) -> String {
        switch priority {
        case .normal: "An item"
        case .alert: "An Alert item"
        case .urgent: "An Urgent item"
        }
    }

    /// "Nothing waiting", "1 thing", "4 things".
    public var headline: String {
        switch total {
        case 0: "Nothing waiting"
        case 1: "1 thing"
        default: "\(total) things"
        }
    }

    // MARK: - File

    public func write(to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(self)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }

    /// nil if missing or unreadable (the widget then says "Open Psst").
    public static func read(from url: URL) -> WidgetSnapshot? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(WidgetSnapshot.self, from: data)
    }
}
