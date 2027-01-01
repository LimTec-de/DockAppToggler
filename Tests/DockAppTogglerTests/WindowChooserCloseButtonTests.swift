import AppKit
import ApplicationServices
import Testing
@testable import DockAppToggler

@MainActor
@Suite(.serialized)
struct WindowChooserCloseButtonTests {
    // Records the button's requests without terminating any running app.
    private final class Application: NSRunningApplication, @unchecked Sendable {
        let pid: pid_t
        var requests: [String] = []
        var hasQuit = false

        init(pid: pid_t) {
            self.pid = pid
            super.init()
        }

        override var processIdentifier: pid_t { pid }
        override var isTerminated: Bool { hasQuit }
        override var icon: NSImage? { nil }

        override func terminate() -> Bool {
            requests.append("quit")
            return true
        }

        override func forceTerminate() -> Bool {
            requests.append("force")
            return true
        }
    }

    /// Keeps the views, the targets of their buttons, alive for the clicks.
    private final class Keeper { var views: [NSView] = [] }
    private let keeper = Keeper()

    private func closeButton(for app: Application, isCGWindowOnly: Bool = false, isAppElement: Bool = true) throws -> WindowControlButton {
        _ = NSApplication.shared
        let entry = WindowInfo(window: AXUIElementCreateApplication(ProcessInfo.processInfo.processIdentifier), name: "App",
                               isCGWindowOnly: isCGWindowOnly, isAppElement: isAppElement, size: CGSize(width: 800, height: 600))
        let view = WindowChooserView(windows: [entry], appName: "App", app: app, dockAnchor: .zero, callback: { _, _ in })
        let button = try #require(view.subviews.compactMap { $0 as? WindowControlButton }.first)
        #expect(button.accessibilityLabel() == button.kind.label)
        keeper.views.append(view)
        return button
    }

    @Test func forcesOnlyAnAppThatIgnoredTheNormalRequest() throws {
        let app = Application(pid: 900_001)
        let first = try closeButton(for: app)
        #expect(first.toolTip == "App beenden")
        first.performClick(nil)
        #expect(app.requests == ["quit"])

        let second = try closeButton(for: app)
        #expect(second.toolTip == "Beenden erzwingen")
        second.performClick(nil)
        #expect(app.requests == ["quit", "force"])
    }

    @Test func anotherAppIsAskedFirst() throws {
        try closeButton(for: Application(pid: 900_002)).performClick(nil)
        #expect(try closeButton(for: Application(pid: 900_003)).kind == .quit)
    }

    @Test func aNewProcessWithTheSameIdentifierIsAskedFirst() throws {
        let app = Application(pid: 900_004)
        try closeButton(for: app).performClick(nil)
        app.hasQuit = true
        #expect(try closeButton(for: Application(pid: 900_004)).kind == .quit)
    }

    @Test func anAppThatShowsWindowsAgainIsAskedFirst() throws {
        let app = Application(pid: 900_005)
        try closeButton(for: app).performClick(nil)
        #expect(try closeButton(for: app, isAppElement: false).kind == .close)
        #expect(try closeButton(for: app).kind == .quit)
    }

    @Test func anAppWithWindowsUnknownToAccessibilityIsNeverForced() throws {
        let app = Application(pid: 900_006)
        try closeButton(for: app, isCGWindowOnly: true).performClick(nil)
        try closeButton(for: app, isCGWindowOnly: true).performClick(nil)
        #expect(app.requests == ["quit", "quit"])
    }
}
