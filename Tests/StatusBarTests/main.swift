import AppKit

// Run only through test_status_bar.py: a real .app is required for status items.
let application = NSApplication.shared
application.setActivationPolicy(.accessory)
let statusBar = NSStatusBar.system
let boundary = statusBar.statusItem(withLength: 20)
boundary.button?.title = "T"
boundary.button?.setAccessibilityIdentifier("test-boundary")
let permanent = statusBar.statusItem(withLength: 0)
permanent.button?.setAccessibilityIdentifier("test-permanent")
let controller = NativeTrayController(
    ownBundle: Bundle.main.bundleIdentifier!,
    boundaryIdentifier: "test-boundary", alwaysHiddenIdentifier: "test-permanent", changed: {}
)

@MainActor func require(_ condition: Bool, _ message: String) {
    guard condition else {
        controller.stop()
        FileHandle.standardError.write(Data("FAILED: \(message)\n".utf8))
        exit(1)
    }
}

Task { @MainActor in
    try await Task.sleep(for: .seconds(1))
    for collapsed in [true, false, true, false] {
        controller.set(collapsed: collapsed, editing: false, alwaysHidden: true)
        try await Task.sleep(for: .seconds(2))
        require(controller.errorMessage == nil, controller.errorMessage ?? "")
        require(controller.isCollapsed == collapsed, "Incorrect collapse state")
    }
    for _ in 0..<10 {
        controller.set(collapsed: true, editing: false, alwaysHidden: true)
        controller.set(collapsed: false, editing: false, alwaysHidden: true)
    }
    try await Task.sleep(for: .seconds(2))
    require(!controller.isCollapsed && controller.errorMessage == nil, "A stale request replaced the last expand")

    controller.set(collapsed: true, editing: false, alwaysHidden: true)
    controller.stop()
    try await Task.sleep(for: .seconds(2))
    require(!controller.isCollapsed && controller.errorMessage == nil, "A pending activation survived stop")

    controller.set(collapsed: false, editing: true, alwaysHidden: true)
    try await Task.sleep(for: .seconds(2))
    require(!controller.isCollapsed && controller.errorMessage == nil, "Editing failed")
    controller.stop()
    // Exercise the notebook presentation on external displays too. The tiny safe
    // width deliberately forces overflow; no display settings are changed.
    let overflowController = NativeTrayController(
        ownBundle: Bundle.main.bundleIdentifier!,
        boundaryIdentifier: "test-boundary", alwaysHiddenIdentifier: "test-permanent",
        overflowArea: { NSScreen.screens.first.map { ($0, 1) } }, changed: {}
    )
    overflowController.set(collapsed: true, editing: false, alwaysHidden: true)
    try await Task.sleep(for: .seconds(2))
    require(overflowController.errorMessage == nil, overflowController.errorMessage ?? "")
    require(!overflowController.isOverflowVisible, "Overflow opened at startup")
    overflowController.toggleFromBoundary()
    try await Task.sleep(for: .seconds(2))
    require(overflowController.isOverflowVisible, "Right-arrow click did not open overflow")
    overflowController.toggleFromBoundary()
    require(!overflowController.isOverflowVisible, "Second click did not close overflow immediately")
    try await Task.sleep(for: .seconds(1))
    require(!overflowController.isOverflowVisible, "A stale request reopened overflow")
    overflowController.set(collapsed: false, editing: true, alwaysHidden: true)
    try await Task.sleep(for: .seconds(1))
    require(!overflowController.isOverflowVisible, "Editing opened overflow without a right-arrow click")
    overflowController.stop()
    print("PASS: collapse, expand, rapid toggles, stop, editing")
    application.terminate(nil)
}
application.run()
