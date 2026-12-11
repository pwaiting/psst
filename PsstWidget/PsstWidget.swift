import PsstCore
import SwiftUI
import WidgetKit

// The desktop widget (M12). It only reads `widget.json`, which the Psst app
// writes beside its data file; tapping it opens Psst (psst://show). It never
// changes anything, so the app stays the only writer of your items.

@main
struct PsstWidgetBundle: WidgetBundle {
    var body: some Widget {
        PsstWidget()
    }
}

struct PsstWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "PsstWidget", provider: SnapshotProvider()) { entry in
            PsstWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
                .widgetURL(URL(string: "psst://show"))
        }
        .configurationDisplayName("Psst")
        .description("What's next, at a glance.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct SnapshotEntry: TimelineEntry {
    let date: Date
    /// nil: Psst hasn't written anything yet (or the file can't be read).
    let snapshot: WidgetSnapshot?
}

struct SnapshotProvider: TimelineProvider {
    /// The widget runs sandboxed, so the Application Support folder it sees is
    /// its own container. Psst's real folder is read through a read-only
    /// exception for this one path (see PsstWidget.entitlements).
    static var fileURL: URL {
        let home = getpwuid(getuid()).map { String(cString: $0.pointee.pw_dir) } ?? NSHomeDirectory()
        return URL(fileURLWithPath: home)
            .appendingPathComponent("Library/Application Support/Psst", isDirectory: true)
            .appendingPathComponent(WidgetSnapshot.fileName)
    }

    func placeholder(in context: Context) -> SnapshotEntry {
        SnapshotEntry(date: Date(), snapshot: WidgetSnapshot(
            generatedAt: Date(),
            rows: [.init(title: "Call the dentist", priority: .alert), .init(title: "Buy milk", priority: .normal)],
            total: 2, doneToday: 1, textHidden: false, refreshAt: nil
        ))
    }

    func getSnapshot(in context: Context, completion: @escaping (SnapshotEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : current())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<SnapshotEntry>) -> Void) {
        let entry = current()
        // Psst reloads the widget whenever what it shows changes; this is a
        // fallback in case Psst isn't running.
        let fallback = Date().addingTimeInterval(30 * 60)
        let next = min(entry.snapshot?.refreshAt ?? fallback, fallback)
        completion(Timeline(entries: [entry], policy: .after(next)))
    }

    private func current() -> SnapshotEntry {
        SnapshotEntry(date: Date(), snapshot: WidgetSnapshot.read(from: Self.fileURL))
    }
}

struct PsstWidgetView: View {
    let entry: SnapshotEntry
    @Environment(\.widgetFamily) private var family

    private var rowLimit: Int {
        switch family {
        case .systemSmall: 1
        case .systemMedium: 3
        default: WidgetSnapshot.rowLimit
        }
    }

    var body: some View {
        if let snapshot = entry.snapshot {
            content(snapshot)
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Label("Psst", systemImage: "bell")
                    .font(.headline)
                Text("Open Psst to see what's next.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private func content(_ snapshot: WidgetSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: "bell")
                Text(snapshot.headline)
                    .font(.headline)
                Spacer(minLength: 0)
            }
            if snapshot.rows.isEmpty {
                Text("Your plate is clear.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            ForEach(Array(snapshot.rows.prefix(rowLimit).enumerated()), id: \.offset) { index, row in
                RowView(row: row, isFocus: index == 0, family: family)
            }
            Spacer(minLength: 0)
            if snapshot.doneToday > 0 {
                Text("Done today: \(snapshot.doneToday)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct RowView: View {
    let row: WidgetSnapshot.Row
    let isFocus: Bool
    let family: WidgetFamily

    private var tint: Color {
        switch row.priority {
        case .normal: .secondary
        case .alert: .orange
        case .urgent: .red
        }
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Circle()
                .fill(tint)
                .frame(width: 7, height: 7)
                .overlay(Circle().stroke(tint, lineWidth: row.waiting ? 2 : 0).frame(width: 11, height: 11))
            VStack(alignment: .leading, spacing: 1) {
                // The first step, when there is one, is the bigger line (as on
                // the panel's focus card).
                Text(row.firstStep ?? row.title)
                    .font(isFocus ? .body.weight(.semibold) : .callout)
                    .lineLimit(family == .systemSmall ? 3 : 1)
                if isFocus, row.firstStep != nil {
                    Text(row.title)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
    }
}
