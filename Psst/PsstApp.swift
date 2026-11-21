import SwiftUI
import PsstCore

@main
struct PsstApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra("Psst", systemImage: "bell") {
            Button("Show Psst") {
                delegate.panelController?.bringToFront()
            }

            // TEMPORARY: removed when quick capture lands in milestone 4.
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
}
