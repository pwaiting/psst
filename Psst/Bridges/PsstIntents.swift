import AppIntents
import PsstCore

// Shortcuts actions (M11): Add to Psst, Show Psst, What's next. They run in
// the Psst app itself and go through the same capture rules as everything else.

enum PriorityChoice: String, AppEnum {
    case normal, alert, urgent

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Priority"
    static let caseDisplayRepresentations: [PriorityChoice: DisplayRepresentation] = [
        .normal: "Normal",
        .alert: "Alert",
        .urgent: "Urgent",
    ]

    var priority: Priority { Priority(rawValue: rawValue) ?? .normal }
}

struct PsstIntentError: Error, LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

struct AddPsstItemIntent: AppIntent {
    static let title: LocalizedStringResource = "Add to Psst"

    @Parameter(title: "Text")
    var text: String

    @Parameter(title: "Priority")
    var priority: PriorityChoice?

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let app = AppDelegate.shared else {
            throw PsstIntentError(message: "Psst isn't ready yet. Try again in a moment.")
        }
        guard app.captureFromOutside(text, priority: priority?.priority, readDates: true, source: "shortcut") != nil else {
            throw PsstIntentError(message: "There was nothing to add.")
        }
        return .result(dialog: "Added to Psst.")
    }
}

struct ShowPsstIntent: AppIntent {
    static let title: LocalizedStringResource = "Show Psst"
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        AppDelegate.shared?.panelController?.bringToFront()
        return .result()
    }
}

struct NextPsstItemIntent: AppIntent {
    static let title: LocalizedStringResource = "What's next in Psst"

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        guard let app = AppDelegate.shared else {
            throw PsstIntentError(message: "Psst isn't ready yet. Try again in a moment.")
        }
        let next = app.store.nextItem()
        let text = next.map { $0.firstStep ?? $0.title } ?? "Nothing. Your plate is clear."
        return .result(value: text, dialog: "\(text)")
    }
}

struct PsstShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: AddPsstItemIntent(),
            phrases: ["Add to \(.applicationName)", "Remind me with \(.applicationName)"],
            shortTitle: "Add to Psst",
            systemImageName: "bell"
        )
        AppShortcut(
            intent: NextPsstItemIntent(),
            phrases: ["What's next in \(.applicationName)"],
            shortTitle: "What's next",
            systemImageName: "list.bullet"
        )
        AppShortcut(
            intent: ShowPsstIntent(),
            phrases: ["Show \(.applicationName)"],
            shortTitle: "Show Psst",
            systemImageName: "bell.badge"
        )
    }
}
