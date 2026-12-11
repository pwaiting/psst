import AppKit
import SwiftUI
import PsstCore

/// The content of the quick-capture window: a text box and a priority choice.
/// Return saves, Option-Return adds a line break, Esc keeps what you typed as a
/// draft for next time.
struct CaptureView: View {
    let capture: QuickCapture
    let store: ItemStore
    let onSubmit: () -> Void
    /// Shift-Return: save and keep the box open for another.
    let onSubmitAndContinue: () -> Void
    let onEscape: () -> Void
    let onFocusLost: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if store.lastSaveError != nil {
                Label("Couldn't save to disk. Your text is kept. Press Return to try again.",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.yellow.opacity(0.3), in: RoundedRectangle(cornerRadius: 6))
            }

            ScrollView {
                InlineTextEditor(
                    text: Binding(
                        get: { capture.draft.text },
                        set: { capture.setText($0) }
                    ),
                    font: .systemFont(ofSize: 17),
                    onReturn: onSubmit,
                    onEscape: onEscape,
                    onFocusLost: onFocusLost,
                    onShiftReturn: onSubmitAndContinue
                )
                .padding(10)
                .overlay(alignment: .topLeading) {
                    if capture.draft.text.isEmpty {
                        Text("What's on your mind?")
                            .font(.system(size: 17))
                            .foregroundStyle(.tertiary)
                            .padding(10)
                            .allowsHitTesting(false)
                    }
                }
            }
            .frame(height: 100)
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))

            // What the text's date phrase will do, with a way out.
            if let parsed = capture.parsed {
                HStack(spacing: 6) {
                    Image(systemName: "calendar")
                    Text("Due \(SnoozedList.wakeText(parsed.dueAt, now: store.currentDate()))")
                        .font(.callout.weight(.medium))
                    if let rule = parsed.repeatRule {
                        Label(rule.text, systemImage: "arrow.triangle.2.circlepath")
                            .font(.caption)
                    }
                    if capture.draft.priority == .normal {
                        Text("as Alert")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Button("Keep as typed") { capture.readsDates = false }
                        .controlSize(.small)
                        .help("Don't read \"\(parsed.phrase)\" as a date. The text is saved exactly as typed.")
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.accentColor.opacity(0.1), in: RoundedRectangle(cornerRadius: 6))
                .accessibilityElement(children: .combine)
            } else if !capture.readsDates {
                HStack(spacing: 6) {
                    Text("Dates in the text are ignored for this one.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("Read dates") { capture.readsDates = true }
                        .controlSize(.small)
                }
            }

            HStack(spacing: 8) {
                ForEach(Array(Priority.allCases.enumerated()), id: \.element) { index, priority in
                    PriorityChoice(
                        priority: priority,
                        shortcut: "⌘\(index + 1)",
                        isSelected: capture.draft.priority == priority
                    ) {
                        capture.setPriority(priority)
                    }
                }
                Spacer()
            }

            HStack {
                Text("Return saves  ·  Shift-Return saves and adds another  ·  Esc keeps a draft")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if capture.savedSinceOpen > 0 {
                    Spacer(minLength: 4)
                    Label("Saved \(capture.savedSinceOpen)", systemImage: "checkmark")
                        .font(.caption)
                        .foregroundStyle(.green)
                }
            }
        }
        .padding(16)
        .frame(width: CapturePanel.size.width, height: CapturePanel.size.height, alignment: .topLeading)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

private struct PriorityChoice: View {
    let priority: Priority
    let shortcut: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(priority.label)
                    .font(.callout.weight(isSelected ? .semibold : .regular))
                Text(shortcut)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .foregroundStyle(isSelected ? priority.labelColor : Color.primary)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                isSelected ? priority.wash : Color.clear,
                in: RoundedRectangle(cornerRadius: 7)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7)
                    .stroke(isSelected ? priority.tint : Color.primary.opacity(0.2), lineWidth: isSelected ? 1.5 : 1)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(priority.label) priority")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
