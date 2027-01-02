import AppKit
import ApplicationServices
import Testing
@testable import DockAppToggler

@MainActor
struct WindowListingTests {
    @Test(.enabled(if: AXIsProcessTrusted()))
    func oneQueryReadsSeveralAttributesAndLeavesOutMissingOnes() throws {
        let finder = try #require(NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first)
        let values = AXUIElementCreateApplication(finder.processIdentifier).values(of: [kAXRoleAttribute, "AXUnknownTestAttribute", kAXTitleAttribute])
        #expect(values[kAXRoleAttribute] as? String == kAXApplicationRole)
        #expect(values[kAXTitleAttribute] as? String == finder.localizedName)
        #expect(values.count == 2)
    }

    /// The element answers no queries, so the state can only come from the listing.
    @Test func chooserUsesTheListedStateInsteadOfAskingAgain() throws {
        _ = NSApplication.shared
        func window(_ pid: pid_t, isMinimized: Bool, isMain: Bool) -> WindowInfo {
            WindowInfo(window: AXUIElementCreateApplication(pid), name: "Window \(pid)", size: CGSize(width: 800, height: 600),
                       isMinimized: isMinimized, isMain: isMain)
        }
        let minimized = window(900_011, isMinimized: true, isMain: false)
        let main = window(900_012, isMinimized: false, isMain: true)
        let view = WindowChooserView(windows: [minimized, main], appName: "App", app: .current, dockAnchor: .zero, callback: { _, _ in })

        #expect(view.topmostWindow == main.window)
        let kinds = view.subviews.compactMap { $0 as? WindowControlButton }.filter { $0.kind != .close }.sorted { $0.tag < $1.tag }.map(\.kind)
        #expect(kinds == [.restore, .minimize])
    }
}
