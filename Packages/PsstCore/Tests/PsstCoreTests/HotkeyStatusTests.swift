import Testing
@testable import PsstCore

@Suite struct HotkeyStatusTests {
    @Test func registeredAndFreeWorks() {
        let status = HotkeyStatus.evaluate(hasShortcut: true, registered: true, takenBySystem: false)
        #expect(status == .working)
        #expect(!status.isProblem)
    }

    @Test func aFailedRegistrationIsAProblem() {
        let status = HotkeyStatus.evaluate(hasShortcut: true, registered: false, takenBySystem: false)
        #expect(status == .registrationFailed)
        #expect(status.isProblem)
    }

    @Test func aFailedRegistrationWinsOverASystemConflict() {
        let status = HotkeyStatus.evaluate(hasShortcut: true, registered: false, takenBySystem: true)
        #expect(status == .registrationFailed)
    }

    @Test func aSystemShortcutOnTheSameKeysIsAProblemEvenIfRegistered() {
        let status = HotkeyStatus.evaluate(hasShortcut: true, registered: true, takenBySystem: true)
        #expect(status == .takenBySystem)
        #expect(status.isProblem)
    }

    @Test func noShortcutIsNotReportedAsAConflict() {
        let status = HotkeyStatus.evaluate(hasShortcut: false, registered: false, takenBySystem: false)
        #expect(status == .noShortcut)
        #expect(!status.isProblem)
    }
}
