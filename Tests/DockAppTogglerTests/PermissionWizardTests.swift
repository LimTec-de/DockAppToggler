import AppKit
import Testing
@testable import DockAppToggler

@MainActor
struct PermissionWizardTests {
    @MainActor private final class Permissions {
        var accessibility = false
        var input = false
        var screen = false

        var steps: [PermissionStep] {
            [
                PermissionStep(title: "Bedienungshilfen", settingsURLString: "",
                               isGranted: { self.accessibility }),
                PermissionStep(title: "Eingabeüberwachung", settingsURLString: "",
                               isGranted: { self.input }, isGrantedAfterRestart: { true }),
                PermissionStep(title: "Bildschirmaufnahme", settingsURLString: "",
                               isGranted: { self.screen }, isGrantedAfterRestart: { true })
            ]
        }
    }

    @Test func allGrantedNeedsNeitherWizardNorRestart() {
        let permissions = Permissions()
        permissions.accessibility = true
        permissions.input = true
        permissions.screen = true
        var progress = PermissionWizardProgress(steps: permissions.steps)
        #expect(progress.refresh() == .complete)
    }

    @Test func nativeSwitchingDoesNotRequireInputMonitoring() {
        #expect(AppPermissionRequester.startupTitles == ["Bedienungshilfen", "Bildschirmaufnahme"])
    }

    @Test func missingPermissionsCompleteWithoutRestartWhenMacOSReportsTheGrant() {
        let permissions = Permissions()
        var progress = PermissionWizardProgress(steps: permissions.steps)
        #expect(progress.refresh() == .permission(0))
        permissions.accessibility = true
        #expect(progress.refresh() == .permission(1))
        permissions.input = true
        #expect(progress.refresh() == .permission(2))
        permissions.screen = true
        #expect(progress.refresh() == .complete)
    }

    @Test func existingPermissionsAreSkippedAndAccessibilityNeedsNoRestart() {
        let permissions = Permissions()
        permissions.input = true
        permissions.screen = true
        var progress = PermissionWizardProgress(steps: permissions.steps)
        #expect(progress.refresh() == .permission(0))
        permissions.accessibility = true
        #expect(progress.refresh() == .complete)
    }

    @Test func cachedPermissionChecksCanBeDeferredUntilTheFinalRestart() {
        let permissions = Permissions()
        permissions.accessibility = true
        var progress = PermissionWizardProgress(steps: permissions.steps)
        #expect(progress.refresh() == .permission(1))
        progress.confirmGrant(at: 1)
        #expect(progress.isDone(permissions.steps[1]))
        #expect(!progress.isDone(permissions.steps[2]))
        #expect(progress.refresh() == .permission(2))
        progress.confirmGrant(at: 2)
        #expect(progress.refresh() == .restart)

        // Confirmations are not grants: a fresh process must query macOS again.
        var afterRestart = PermissionWizardProgress(steps: permissions.steps)
        #expect(afterRestart.refresh() == .permission(1))
        permissions.input = true
        #expect(afterRestart.refresh() == .permission(2))
    }

    @Test func accessibilityCannotBeSkippedByConfirmation() {
        let permissions = Permissions()
        var progress = PermissionWizardProgress(steps: permissions.steps)
        progress.confirmGrant(at: 0)
        #expect(progress.refresh() == .permission(0))
    }

    @Test func grantArrivingBeforeContinueClickDoesNotSkipNextPermission() {
        let permissions = Permissions()
        permissions.accessibility = true
        var progress = PermissionWizardProgress(steps: permissions.steps)
        #expect(progress.refresh() == .permission(1))
        permissions.input = true
        progress.confirmGrant(at: 1)
        #expect(progress.refresh() == .permission(2))
    }

    @Test func featureRequestsPreserveStartupStepsAndDeferredGrants() {
        let permissions = Permissions()
        permissions.accessibility = true
        var progress = PermissionWizardProgress(steps: permissions.steps)
        progress.confirmGrant(at: 1)
        progress.include(steps: [permissions.steps[0], permissions.steps[1]])
        #expect(progress.steps.count == 3)
        #expect(progress.refresh() == .permission(2))
        permissions.screen = true
        #expect(progress.refresh() == .restart)
    }

    @Test func newlyAddedMissingStepPreventsPrematureRestart() {
        let permissions = Permissions()
        permissions.accessibility = true
        var progress = PermissionWizardProgress(steps: Array(permissions.steps.prefix(2)))
        progress.confirmGrant(at: 1)
        progress.include(steps: permissions.steps)
        #expect(progress.refresh() == .permission(2))
    }

    @Test func revokedPermissionIsRecheckedBeforeSetupCompletes() {
        let permissions = Permissions()
        permissions.accessibility = true
        var progress = PermissionWizardProgress(steps: permissions.steps)
        #expect(progress.refresh() == .permission(1))
        permissions.accessibility = false
        permissions.input = true
        #expect(progress.refresh() == .permission(0))
        permissions.accessibility = true
        #expect(progress.refresh() == .permission(2))
    }

    @Test func systemDialogMustFinishBeforeAdvancingEvenIfGrantArrivesEarly() {
        var microphoneGranted = false
        let microphone = PermissionStep(title: "Mikrofon", settingsURLString: "",
                                       isGranted: { microphoneGranted },
                                       requestAccess: { _ in })
        let speech = PermissionStep(title: "Spracherkennung", settingsURLString: "",
                                   isGranted: { false },
                                   requestAccess: { _ in })
        var progress = PermissionWizardProgress(steps: [microphone, speech])
        #expect(progress.beginRequest(at: 0) == true)
        microphoneGranted = true
        #expect(progress.refresh() == .permission(0))
        #expect(progress.beginRequest(at: 0) == false)
        #expect(progress.beginRequest(at: 1) == false)
        progress.finishRequest()
        #expect(progress.refresh() == .permission(1))
        #expect(progress.beginRequest(at: 1) == true)
    }

    @Test func deniedSystemConsentCannotBeSkippedByConfirmation() {
        let step = PermissionStep(title: "Mikrofon", settingsURLString: "",
                                  isGranted: { false },
                                  requestAccess: { _ in })
        var progress = PermissionWizardProgress(steps: [step])
        #expect(progress.beginRequest(at: 0) == true)
        progress.finishRequest()
        progress.confirmGrant(at: 0)
        #expect(progress.refresh() == .permission(0))
        #expect(progress.beginRequest(at: 0) == true)
    }

    @Test func addingStepsDuringSystemConsentPreservesOrderAndDefersRestart() {
        var microphoneGranted = false
        let microphone = PermissionStep(title: "Mikrofon", settingsURLString: "",
                                       isGranted: { microphoneGranted },
                                       requestAccess: { _ in })
        let screen = PermissionStep(title: "Bildschirmaufnahme", settingsURLString: "",
                                    isGranted: { false }, isGrantedAfterRestart: { true })
        var progress = PermissionWizardProgress(steps: [microphone])
        #expect(progress.beginRequest(at: 0) == true)
        progress.include(steps: [microphone, screen])
        microphoneGranted = true
        #expect(progress.refresh() == .permission(0))
        progress.finishRequest()
        #expect(progress.refresh() == .permission(1))
        progress.confirmGrant(at: 1)
        #expect(progress.refresh() == .restart)
    }

    /// Presents the real window with simulated grants; opens no System Settings pane.
    @Test func assistantRestartsOnceWhenANewProcessSeesTheGrant() async throws {
        _ = NSApplication.shared
        var accessibility = false
        var visibleToNewProcess = false
        var restarts = 0
        var finished = 0
        PermissionAssistantWindowController.present(
            steps: [
                PermissionStep(title: "Bedienungshilfen", settingsURLString: "", isGranted: { accessibility }),
                PermissionStep(title: "Bildschirmaufnahme", settingsURLString: "", isGranted: { false },
                               isGrantedAfterRestart: { visibleToNewProcess })
            ],
            onGranted: { finished += 1 }, onRestart: { restarts += 1 }
        )
        let window = try #require(NSApp.windows.first { $0.title == "Berechtigungen erteilen" })
        defer { window.close() }

        accessibility = true
        try await Task.sleep(for: .seconds(1))
        #expect(restarts == 0, "Must not restart before every permission is granted")

        visibleToNewProcess = true
        try await Task.sleep(for: .seconds(6))
        #expect(restarts == 1)
        #expect(finished == 0, "Startup continues in the new process, not in this one")
    }
}
