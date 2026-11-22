import KeyboardShortcuts
import SwiftUI
import PsstCore

@main
struct PsstApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra("Psst", systemImage: "bell") {
            MenuContent(delegate: delegate, capture: delegate.quickCapture, hotkey: delegate.captureHotkey)
        }
    }
}

/// The bell menu. A separate view so it re-reads the draft state each time.
private struct MenuContent: View {
    let delegate: AppDelegate
    let capture: QuickCapture
    let hotkey: CaptureHotkey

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

        // TEMPORARY: removed later in milestone 4.
        Divider()
        Menu("Add Test Item") {
            Button("Normal") { delegate.addTestItem(.normal) }
            Button("Alert") { delegate.addTestItem(.alert) }
            Button("Urgent") { delegate.addTestItem(.urgent) }
        }

        Divider()
        Button("Quit Psst") {
            NSApp.terminate(nil)
        }
        .keyboardShortcut("q")
    }
}
