import AppKit
import ApplicationServices
import CoreGraphics

struct AppPermissionState: Equatable {
    let accessibilityGranted: Bool
    let screenRecordingGranted: Bool

    static var current: AppPermissionState {
        AppPermissionState(
            accessibilityGranted: AXIsProcessTrusted(),
            screenRecordingGranted: CGPreflightScreenCaptureAccess()
        )
    }
}

@MainActor
enum AppPermissionRequester {
    @discardableResult
    static func requestAccessibilityIfNeeded(openSettings: Bool = true) -> Bool {
        AppPermissionMonitor.shared.start()
        if AXIsProcessTrusted() { return true }
        // No system prompt — the self-advancing wizard guides the user instead.
        if openSettings {
            presentWizard(titles: ["Bedienungshilfen"])
        }
        return false
    }

    @discardableResult
    static func requestScreenRecordingIfNeeded(openSettings: Bool = true) -> Bool {
        AppPermissionMonitor.shared.start()
        if CGPreflightScreenCaptureAccess() { return true }
        if openSettings {
            presentWizard(titles: ["Bildschirmaufnahme"])
        }
        return false
    }

    // MARK: - Wizard

    static let startupTitles = ["Bedienungshilfen", "Bildschirmaufnahme"]
    private static var startupCompletion: (() -> Void)?

    /// Always recheck all permissions, including after a restart or dismissed setup.
    static func checkStartupPermissions(onGranted: @escaping () -> Void) {
        startupCompletion = onGranted
        presentWizard(titles: startupTitles)
    }

    /// Permissions the tray popup needs: Accessibility (to read the other apps' icons) and
    /// Screen Recording (to render the real tray-icon images).
    static func presentTrayPopupWizard() {
        presentWizard(titles: ["Bedienungshilfen", "Bildschirmaufnahme"])
    }

    /// Native hotkeys need no input-monitoring grant; window actions and previews need AX + capture.
    static func presentShortcutWizard() {
        presentWizard(titles: startupTitles)
    }

    /// True while the app waits for permissions, also after the assistant was closed.
    static var isSetupPending: Bool { startupCompletion != nil }

    static func resumeSetup() {
        presentWizard(titles: startupTitles)
    }

    static func wizardDidFinish() {
        let completion = startupCompletion
        startupCompletion = nil
        completion?()
    }

    private static func presentWizard(titles: [String]) {
        // Feature-specific requests must not replace an ongoing startup check.
        let steps = (startupCompletion == nil ? titles : startupTitles).map { step(for: $0) }
        PermissionAssistantWindowController.present(steps: steps, onGranted: wizardDidFinish)
    }

    private static func step(for title: String) -> PermissionStep {
        let base = "x-apple.systempreferences:com.apple.preference.security?"
        switch title {
        case "Bedienungshilfen":
            return PermissionStep(title: title, purpose: "Fenster anderer Apps anzeigen und steuern",
                                  settingsURLString: base + "Privacy_Accessibility",
                                  isGranted: { AXIsProcessTrusted() },
                                  resetEntry: { try await resetEntry(service: "Accessibility") })
        case "Bildschirmaufnahme":
            return PermissionStep(title: title, purpose: "Fenstervorschauen und App-Namen anzeigen",
                                  settingsURLString: base + "Privacy_ScreenCapture",
                                  isGranted: { CGPreflightScreenCaptureAccess() },
                                  isGrantedAfterRestart: isScreenRecordingGrantedInNewProcess,
                                  resetEntry: { try await resetEntry(service: "ScreenCapture") })
        default:
            preconditionFailure("Unknown permission: \(title)")
        }
    }

    // MARK: - Helper processes

    /// Launch argument that makes the app report the screen recording grant and exit.
    static let screenRecordingCheckArgument = "--check-screen-recording"

    /// A running process may keep its first answer; a child process asks macOS anew
    /// and is judged by this app's own grant.
    private static func isScreenRecordingGrantedInNewProcess() async -> Bool {
        guard let executable = Bundle.main.executableURL else { return false }
        do {
            return try await run(executable, arguments: [screenRecordingCheckArgument]) == 0
        } catch {
            Logger.error("Screen recording check failed: \(error.localizedDescription)")
            return false
        }
    }

    private struct ResetError: LocalizedError {
        let status: Int32
        var errorDescription: String? { "tccutil exited with status \(status)" }
    }

    private static func resetEntry(service: String) async throws {
        let status = try await run(URL(fileURLWithPath: "/usr/bin/tccutil"),
                                   arguments: ["reset", service, Bundle.main.bundleIdentifier ?? ""])
        guard status == 0 else { throw ResetError(status: status) }
    }

    private static func run(_ executable: URL, arguments: [String]) async throws -> Int32 {
        try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            process.executableURL = executable
            process.arguments = arguments
            process.terminationHandler = { continuation.resume(returning: $0.terminationStatus) }
            do {
                try process.run()
            } catch {
                continuation.resume(throwing: error)
            }
        }
    }
}

@MainActor
final class AppPermissionMonitor {
    static let shared = AppPermissionMonitor()

    private var timer: Timer?
    private var lastState = AppPermissionState.current

    private init() {}

    func start() {
        guard timer == nil else { return }
        lastState = AppPermissionState.current

        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { _ in
            Task { @MainActor in
                AppPermissionMonitor.shared.publishIfNeeded()
            }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func publishIfNeeded() {
        let currentState = AppPermissionState.current
        guard currentState != lastState else { return }

        lastState = currentState
        NotificationCenter.default.post(
            name: .appPermissionsChanged,
            object: nil,
            userInfo: ["state": currentState]
        )
    }
}

extension Notification.Name {
    static let appPermissionsChanged = Notification.Name("appPermissionsChanged")
}
