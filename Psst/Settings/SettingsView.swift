import AppKit
import KeyboardShortcuts
import SwiftUI
import PsstCore

/// The Settings window. A plain `NSWindow` rather than SwiftUI's `Settings`
/// scene, which is unreliable to open from a menu-bar-only app.
@MainActor
final class SettingsWindowController {
    private let window: NSWindow

    init(settings: SettingsStore, sound: NudgeSound, reminders: RemindersBridge?, calendar: CalendarHoldSource) {
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 620),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Psst Settings"
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: SettingsView(
            settings: settings,
            reminders: reminders,
            calendar: calendar,
            preview: { [weak sound] name in sound?.preview(name) }
        ))
        window.center()
    }

    func show() {
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }
}

/// Every setting saves the moment it changes.
struct SettingsView: View {
    let settings: SettingsStore
    let reminders: RemindersBridge?
    let calendar: CalendarHoldSource
    let preview: @MainActor (String) -> Void

    var body: some View {
        Form {
            Section("Nudges") {
                Stepper(value: binding(\.alertIntervalMinutes), in: AppSettings.alertIntervalRange) {
                    Text("Alert repeats every \(settings.settings.alertIntervalMinutes) min")
                }
                Stepper(value: binding(\.urgentIntervalMinutes), in: AppSettings.urgentIntervalRange) {
                    Text("Urgent repeats every \(settings.settings.urgentIntervalMinutes) min")
                }
                Text("The first nudge comes one interval after you capture an item.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Sounds") {
                soundPicker("Alert", \.alertSound)
                soundPicker("Urgent", \.urgentSound)
                soundPicker("Urgent, ignored 3 times", \.escalatedSound)
            }

            Section("Quiet hours") {
                Toggle("Quiet hours", isOn: binding(\.quietHours.enabled))
                if settings.settings.quietHours.enabled {
                    DatePicker("From", selection: timeBinding(\.quietHours.startMinute), displayedComponents: .hourAndMinute)
                    DatePicker("To", selection: timeBinding(\.quietHours.endMinute), displayedComponents: .hourAndMinute)
                }
                Text("During quiet hours Alerts wait and arrive once it's over. Urgent items still appear, without sound.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Panel") {
                Picker("Up next shows", selection: binding(\.upNextLimit)) {
                    ForEach(AppSettings.upNextChoices, id: \.self) { count in
                        Text(count == 0 ? "All items" : "\(count) items").tag(count)
                    }
                }
                Picker("Countdown to the next nudge", selection: binding(\.countdownStyle)) {
                    ForEach(CountdownStyle.allCases, id: \.self) { style in
                        Text(style.label).tag(style)
                    }
                }
                Toggle("Small celebration on Done (sound and check mark)", isOn: binding(\.celebration))
                Stepper(value: binding(\.focusMinutes), in: AppSettings.focusMinutesRange, step: 5) {
                    Text("Start blocks last \(settings.settings.focusMinutes) min")
                }
            }

            Section("Notifications") {
                Toggle("Hide item text in notification banners", isOn: binding(\.hideNotificationText))
            }

            Section("Quick Capture") {
                KeyboardShortcuts.Recorder("Hotkey", name: .quickCapture)
            }

            Section("Calendar") {
                Toggle("Hold nudges during busy calendar events", isOn: binding(\.calendarHold))
                Text("While you're in a meeting, Alerts wait until it ends and Urgents come silently, with their text hidden in banners and the widget. All-day, free, tentative and declined events don't count.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if settings.settings.calendarHold {
                    Text(calendar.statusText)
                        .font(.caption)
                }
            }

            Section("From your iPhone (Apple Reminders)") {
                Toggle("Bring in the Reminders list \"Psst\"", isOn: binding(\.remindersInbox))
                Text("Say \"Hey Siri, add call the dentist to my Psst list\" on your iPhone, Watch or in the car. Psst brings it in and ticks it off in Reminders.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if settings.settings.remindersInbox, let reminders {
                    Text(reminders.statusText)
                        .font(.caption)
                }
            }

            if settings.lastSaveError != nil {
                Label("Couldn't save settings to disk. They apply until Psst quits.", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
        }
        .formStyle(.grouped)
        .frame(minWidth: 420, minHeight: 480)
    }

    private func soundPicker(_ title: String, _ keyPath: WritableKeyPath<AppSettings, String>) -> some View {
        HStack {
            Picker(title, selection: binding(keyPath)) {
                ForEach(AppSettings.soundChoices, id: \.self) { name in
                    Text(name).tag(name)
                }
            }
            Button {
                preview(settings.settings[keyPath: keyPath])
            } label: {
                Image(systemName: "speaker.wave.2")
            }
            .buttonStyle(.borderless)
            .help("Play it")
        }
    }

    private func binding<Value>(_ keyPath: WritableKeyPath<AppSettings, Value>) -> Binding<Value> {
        Binding(
            get: { settings.settings[keyPath: keyPath] },
            set: { value in settings.update { $0[keyPath: keyPath] = value } }
        )
    }

    /// Minutes after midnight shown as a time of day.
    private func timeBinding(_ keyPath: WritableKeyPath<AppSettings, Int>) -> Binding<Date> {
        Binding(
            get: {
                let minutes = settings.settings[keyPath: keyPath]
                let midnight = Calendar.current.startOfDay(for: Date())
                return Calendar.current.date(byAdding: .minute, value: minutes, to: midnight) ?? midnight
            },
            set: { date in
                let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
                let minutes = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
                settings.update { $0[keyPath: keyPath] = minutes }
            }
        )
    }
}
