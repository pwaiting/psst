import SwiftUI
import PsstCore

// Milestone 6: the morning review, the Done today list and the gentle
// "keeps getting pushed back" prompt. Rules live in PsstCore (`MorningReview`,
// `ItemStore`, `PsstItem.offersRethink`); these views only draw them.

extension ItemActions {
    /// Actions for a "choose a time" menu (the same times and picker as
    /// Snooze…) that does something other than a plain snooze: Later, Fresh
    /// start, or "Pick a real time". The time for a menu entry is worked out
    /// when it is chosen, not when the menu was drawn.
    static func timed(_ perform: @escaping (Date) -> Bool) -> ItemActions {
        ItemActions(
            done: {},
            rename: { _ in false },
            gotIt: {},
            snoozeKind: { kind in
                guard let option = SnoozeChoices.options(now: Date()).first(where: { $0.kind == kind }) else { return }
                _ = perform(option.date)
            },
            snoozeAt: perform,
            snoozeOptions: SnoozeChoices.options(now: Date())
        )
    }
}

/// "Good morning": yesterday's unfinished items, each with Keep, Drop and
/// Later…, then "Keep the rest" and, for a big pile, "Fresh start…".
struct MorningReviewCard: View {
    let review: MorningReview
    let now: Date
    let keep: (PsstItem) -> Void
    let drop: (PsstItem) -> Void
    let later: (PsstItem, Date) -> Bool
    let keepRest: () -> Void
    let freshStart: (Date) -> Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(review.greeting)
                    .font(.headline)
                if let line = review.yesterdayLine {
                    Text(line)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }

            ForEach(review.items) { item in
                CarryoverRow(
                    item: item,
                    keep: { keep(item) },
                    drop: { drop(item) },
                    later: { later(item, $0) }
                )
            }

            HStack(spacing: 10) {
                Button("Keep the rest", action: keepRest)
                    .help("Keep everything that's left. It comes back tomorrow morning.")
                if review.offersFreshStart {
                    SnoozeButton(
                        actions: .timed(freshStart),
                        title: "everything except Urgent",
                        size: .regular,
                        label: "Fresh start…"
                    )
                    .help("Move \(review.freshStartCount) items (everything except Urgent) to a time you choose. You can undo it.")
                }
            }
            .controlSize(.regular)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .contain)
    }
}

private struct CarryoverRow: View {
    let item: PsstItem
    let keep: () -> Void
    let drop: () -> Void
    let later: (Date) -> Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Circle()
                    .fill(item.priority.tint)
                    .frame(width: 8, height: 8)
                    .accessibilityLabel(item.priority.label)
                Text(item.title)
                    .font(.callout)
                    .lineLimit(3)
                Spacer(minLength: 0)
            }
            HStack(spacing: 8) {
                Button("Keep", action: keep)
                    .help("Keep it on the list. It's offered again tomorrow morning.")
                Button("Drop", action: drop)
                    .help("Let it go. It's kept in the data file, and you can undo for 10 seconds.")
                SnoozeButton(actions: .timed(later), title: item.title, size: .small, label: "Later…")
            }
            .controlSize(.small)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(item.priority.wash, in: RoundedRectangle(cornerRadius: 8))
    }
}

/// Shown under the focus card when it has been pushed back
/// `PsstItem.rethinkThreshold` times. Kind, never "you failed".
struct RethinkCard: View {
    let item: PsstItem
    let commit: (Date) -> Bool
    let drop: () -> Void
    let keepGoing: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("This one keeps getting pushed back. That's normal. Would something else help?")
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                SnoozeButton(actions: .timed(commit), title: item.title, size: .small, label: "Pick a real time…")
                Button("Drop it", action: drop)
                    .help("Let it go. You can undo for 10 seconds.")
                Button("Keep going", action: keepGoing)
                    .help("Leave it as it is.")
            }
            .controlSize(.small)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
        .accessibilityElement(children: .contain)
    }
}

/// "Done today: N", a disclosure like the snoozed list. Expanded, it lists what
/// was finished today, newest first, each with "Not done" in case of a slip.
struct DoneTodaySection: View {
    let items: [PsstItem]
    @Binding var expanded: Bool
    let notDone: (PsstItem) -> Void

    private static let listHeight: CGFloat = 180

    var body: some View {
        VStack(spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) { expanded.toggle() }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                    Image(systemName: "checkmark.circle.fill")
                        .font(.caption)
                    Text("Done today: \(items.count)")
                        .font(.caption)
                }
                .foregroundStyle(.secondary)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Done today: \(items.count)")
            .accessibilityValue(expanded ? "expanded" : "collapsed")

            if expanded {
                ViewThatFits(in: .vertical) {
                    list
                    ScrollView { list }
                }
                .frame(maxHeight: Self.listHeight)
            }
        }
    }

    private var list: some View {
        VStack(spacing: 4) {
            ForEach(items) { item in
                HStack(spacing: 8) {
                    Image(systemName: "checkmark")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(item.title)
                        .font(.callout)
                        .strikethrough()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 0)
                    Button("Not done") { notDone(item) }
                        .controlSize(.small)
                        .help("Put it back on the list.")
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 10)
    }
}

/// The focus card's repeat menu (M9). The weekday and day of the month come
/// from the item's due time, or today.
struct RepeatMenu: View {
    let item: PsstItem
    let setRepeat: (RepeatRule?) -> Void

    private var anchor: Date { item.dueAt ?? Date() }
    private var weekday: Int { Calendar.current.component(.weekday, from: anchor) }
    private var dayOfMonth: Int { Calendar.current.component(.day, from: anchor) }

    var body: some View {
        Menu {
            Button(RepeatRule.daily.text) { setRepeat(.daily) }
            Button(RepeatRule.weekdaysOnly.text) { setRepeat(.weekdaysOnly) }
            Button(RepeatRule.weekly(on: [weekday]).text) { setRepeat(.weekly(on: [weekday])) }
            Button(RepeatRule.monthly(on: dayOfMonth).text) { setRepeat(.monthly(on: dayOfMonth)) }
            Button(RepeatRule.every(2).text) { setRepeat(.every(2)) }
            Button(RepeatRule.afterDone(7).text) { setRepeat(.afterDone(7)) }
            if item.repeatRule != nil {
                Divider()
                Button("Stop repeating") { setRepeat(nil) }
            }
        } label: {
            Image(systemName: "arrow.triangle.2.circlepath")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(item.repeatRule?.text ?? "Repeat")
        .accessibilityLabel("Repeat: \(item.repeatRule?.text ?? "none")")
    }
}
