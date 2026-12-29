/// DockAppToggler: A macOS utility that enhances Dock functionality by providing window management
/// and app control features through Dock icon interactions.
///
/// Features:
/// - Window selection for apps with multiple windows
/// - Single-click to hide active apps
/// - Double-click to terminate active apps
/// - Modern UI with hover effects and animations
/// - Visible on all spaces when "displays have separate spaces" is active

@preconcurrency import Foundation
import AppKit
import Carbon
import Sparkle
import Cocoa
import ApplicationServices
import UserNotifications
import ServiceManagement

// MARK: - Application Entry Point

// Permission assistant helper: answer and exit before any app setup.
if CommandLine.arguments.contains(AppPermissionRequester.screenRecordingCheckArgument) {
    exit(CGPreflightScreenCaptureAccess() ? 0 : 1)
}

// Add near the start of the application entry point
Logger.info("Starting Dock App Toggler...")

// Check command line arguments
let shouldSkipUpdateCheck = CommandLine.arguments.contains("--s")

// Initialize app components
let app = NSApplication.shared

// Configure the app as an accessory before creating status-bar items.
app.setActivationPolicy(.accessory)

AppPermissionMonitor.shared.start()

// Check if displays have separate spaces and log the status
Logger.info("Displays have separate spaces: \(NSScreen.displaysHaveSeparateSpaces)")

// Initialize multi-display manager to handle separate spaces
let multiDisplayManager = MultiDisplayManager.shared

// Ensure app presence on all screens if needed
if NSScreen.displaysHaveSeparateSpaces {
    Logger.info("Configuring app for multiple displays with separate spaces")
    multiDisplayManager.ensureAppPresenceOnAllScreens()
}

// Create the shared updater controller - always create it, but control auto-check behavior
let sharedUpdater = SPUStandardUpdaterController(
    startingUpdater: !shouldSkipUpdateCheck,  // Only start the updater if not skipping
    updaterDelegate: nil,
    userDriverDelegate: UpdateController()
)

// Create and store all controllers to prevent deallocation
let appController = (
    statusBar: StatusBarController(updater: sharedUpdater),
    updater: sharedUpdater,
    multiDisplay: multiDisplayManager  // Add the multi-display manager to the tuple
)

// Keep settings available during setup; start permission-dependent features only
// after every permission is verified in the running process.
var dockWatcher: DockWatcher?
var statusBarWatcher: StatusBarWatcher?
var activeAppGlow: ActiveAppGlow?
var inactiveWindowDimmer: InactiveWindowDimmer?
DispatchQueue.main.async {
    AppPermissionRequester.checkStartupPermissions {
        dockWatcher = DockWatcher()
        statusBarWatcher = StatusBarWatcher()
        activeAppGlow = ActiveAppGlow()
        inactiveWindowDimmer = InactiveWindowDimmer()
        _ = KeyboardShortcutMonitor.shared
        HelpWindowController.showIfNeeded()
    }
}

// Start the application
app.run()
