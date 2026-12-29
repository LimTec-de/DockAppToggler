import AppKit
import Testing
@testable import DockAppToggler

struct DockPressGestureTests {
    private let icon = CGPoint(x: 500, y: 1400)

    @Test func plainClickIsOurs() {
        var press = DockPressGesture()
        let withheld = press.begin(at: icon, isOnAppIcon: true, modifiers: [])
        #expect(withheld)
        let handedOver = press.drag(to: CGPoint(x: 503, y: 1402))
        #expect(!handedOver)
        let release = press.end()
        #expect(release == .click)
    }

    @Test func clickElsewhereAfterADockClickIsNeverWithheld() {
        var press = DockPressGesture()
        _ = press.begin(at: icon, isOnAppIcon: true, modifiers: [])
        _ = press.end()
        let withheld = press.begin(at: CGPoint(x: 500, y: 300), isOnAppIcon: false, modifiers: [])
        #expect(!withheld)
        let release = press.end()
        #expect(release == .elsewhere)
    }

    @Test(arguments: [CGEventFlags.maskCommand, .maskControl, .maskAlternate, .maskShift])
    func modifierClickBelongsToTheDock(modifier: CGEventFlags) {
        var press = DockPressGesture()
        let withheld = press.begin(at: icon, isOnAppIcon: true, modifiers: modifier)
        #expect(!withheld)
        let release = press.end()
        #expect(release == .ownedByDock)
    }

    @Test func capsLockDoesNotChangeAClick() {
        var press = DockPressGesture()
        let withheld = press.begin(at: icon, isOnAppIcon: true, modifiers: .maskAlphaShift)
        #expect(withheld)
    }

    @Test func dragIsHandedToTheDockOnce() {
        var press = DockPressGesture()
        _ = press.begin(at: icon, isOnAppIcon: true, modifiers: [])
        let handedOver = press.drag(to: CGPoint(x: 510, y: 1400))
        #expect(handedOver)
        let handedOver2 = press.drag(to: CGPoint(x: 520, y: 1400))
        #expect(!handedOver2)
        let handedOver3 = press.hold(pressID: press.pressID)
        #expect(!handedOver3)
        let release = press.end()
        #expect(release == .ownedByDock)
    }

    @Test func longPressIsHandedToTheDockOnlyForTheSamePress() {
        var press = DockPressGesture()
        _ = press.begin(at: icon, isOnAppIcon: true, modifiers: [])
        let first = press.pressID
        let release = press.end()
        #expect(release == .click)
        let handedOver = press.hold(pressID: first)
        #expect(!handedOver)

        _ = press.begin(at: icon, isOnAppIcon: true, modifiers: [])
        let handedOver2 = press.hold(pressID: first)
        #expect(!handedOver2)
        let handedOver3 = press.hold(pressID: press.pressID)
        #expect(handedOver3)
        let release2 = press.end()
        #expect(release2 == .ownedByDock)
    }
}

struct ChooserWatchdogTests {
    @Test func restingPointerKeepsChooserOpenAndRestartsTheTimeout() {
        var watchdog = ChooserWatchdog()
        watchdog.noteInteraction(at: 100)
        let closes = watchdog.shouldClose(at: 131, isPointerInside: true)
        #expect(!closes)
        let closes2 = watchdog.shouldClose(at: 160, isPointerInside: false)
        #expect(!closes2)
        let closes3 = watchdog.shouldClose(at: 162, isPointerInside: false)
        #expect(closes3)
    }
}

struct MemoryActionTests {
    @Test(arguments: [(120.0, MemoryAction.none), (300, .cleanup), (450, .aggressiveCleanup),
                      (700, .aggressiveCleanup), (701, .restart)])
    func restartsOnlyAboveTheRestartThreshold(residentMB: Double, expected: MemoryAction) {
        #expect(MemoryAction(residentMB: residentMB) == expected)
    }
}

@MainActor
struct WindowStateCleanupTests {
    @Test func terminatedAppLosesItsWindowStates() {
        let service = AccessibilityService.shared
        let app = NSRunningApplication.current
        service.windowStates[app.processIdentifier] = []
        // In-process notification only; nothing is terminated.
        NSWorkspace.shared.notificationCenter.post(
            name: NSWorkspace.didTerminateApplicationNotification, object: NSWorkspace.shared,
            userInfo: [NSWorkspace.applicationUserInfoKey: app]
        )
        #expect(service.windowStates[app.processIdentifier] == nil)
    }
}
