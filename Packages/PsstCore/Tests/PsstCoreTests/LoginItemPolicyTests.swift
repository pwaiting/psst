import Foundation
import Testing
@testable import PsstCore

@Suite struct LoginItemPolicyTests {
    @Test func theFirstReleaseLaunchRegistersAndRemembers() {
        #expect(LoginItemPolicy.launchAction(hasStoredDecision: false, isDebugBuild: false) == .registerAndRemember)
    }

    @Test func aStoredDecisionIsNeverSecondGuessed() {
        // Including when the user has since turned it off: Psst can't tell, and
        // mustn't re-enable it. Whatever the status, a stored decision means hands off.
        #expect(LoginItemPolicy.launchAction(hasStoredDecision: true, isDebugBuild: false)
                == .leaveAlone(.alreadyDecided))
    }

    @Test func debugBuildsNeverRegisterAndDontUseUpTheDefault() {
        #expect(LoginItemPolicy.launchAction(hasStoredDecision: false, isDebugBuild: true)
                == .leaveAlone(.debugBuild))
        #expect(LoginItemPolicy.launchAction(hasStoredDecision: true, isDebugBuild: true)
                == .leaveAlone(.debugBuild))
    }

    @Test func registeringIsAtMostOnceAcrossLaunches() {
        // Simulates three launches of a release build: the app stores the decision
        // the first time it is told to register.
        var stored = false
        var registrations = 0
        for _ in 0..<3 {
            if LoginItemPolicy.launchAction(hasStoredDecision: stored, isDebugBuild: false) == .registerAndRemember {
                registrations += 1
                stored = true
            }
        }
        #expect(registrations == 1)
    }

    @Test func notFoundAndNotRegisteredBothMeanOff() {
        // Seen in step 0: a never-registered app reports notFound, an unregistered one notRegistered.
        #expect(LoginItemStatus.notFound.isOn == false)
        #expect(LoginItemStatus.notRegistered.isOn == false)
        #expect(LoginItemStatus.enabled.isOn)
        #expect(LoginItemStatus.requiresApproval.isOn, "the user asked for it; it just needs approving")
    }

    @Test func theToggleFlipsTheLiveState() {
        #expect(LoginItemPolicy.toggleAction(for: .notFound) == .register)
        #expect(LoginItemPolicy.toggleAction(for: .notRegistered) == .register)
        #expect(LoginItemPolicy.toggleAction(for: .enabled) == .unregister)
        #expect(LoginItemPolicy.toggleAction(for: .requiresApproval) == .unregister)
    }
}
