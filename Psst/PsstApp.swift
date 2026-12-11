import KeyboardShortcuts
import SwiftUI
import PsstCore

@main
struct PsstApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra {
            MenuContent(
                delegate: delegate,
                capture: delegate.quickCapture,
                hotkey: delegate.captureHotkey,
                notifications: delegate.notifications,
                launchAtLogin: delegate.launchAtLogin
            )
        } label: {
            BellLabel(bell: delegate.bell)
        }
    }
}

/// The menu-bar icon: rings on a nudge, shows a dot while one is unanswered.
private struct BellLabel: View {
    let bell: BellIcon

    var body: some View {
        Image(systemName: bell.symbol)
            .accessibilityLabel("Psst")
    }
}

/// The bell menu. A separate view so it re-reads the draft state each time.
private struct MenuContent: View {
    let delegate: AppDelegate
    let capture: QuickCapture
    let hotkey: CaptureHotkey
    let notifications: NotificationService
    let launchAtLogin: LaunchAtLogin

    var body: some View {
        Button("Show Psst") {
            delegate.panelController?.bringToFront()
        }

        Button(capture.hasDraft ? "Quick Capture (draft saved)" : "Quick Capture") {
            delegate.captureController?.open(source: "menu")
        }
        .globalKeyboardShortcut(.quickCapture)

        if let problem = hotkey.problemMessage {
            Text(problem)
        }

        if let problem = notifications.problemMessage {
            Divider()
            Text(problem)
            Button("Open Notification Settings…") {
                notifications.openSystemSettings()
            }
        }

        Divider()
        Button("Settings…") {
            delegate.showSettings()
        }
        .keyboardShortcut(",")
        Toggle("Launch at Login", isOn: Binding(
            get: { launchAtLogin.status.isOn },
            set: { _ in launchAtLogin.toggle() }
        ))
        if let problem = launchAtLogin.problemMessage {
            Text(problem)
            Button("Open Login Items Settings…") {
                launchAtLogin.openSystemSettings()
            }
        }

        Divider()
        Button("Quit Psst") {
            NSApp.terminate(nil)
        }
        .keyboardShortcut("q")
    }
}
