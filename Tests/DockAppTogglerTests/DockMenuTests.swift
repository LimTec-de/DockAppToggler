import AppKit
import ApplicationServices
import Testing
@testable import DockAppToggler

/// Opens the context menu of an icon in the real Dock for a moment.
@MainActor
@Suite(.enabled(if: ProcessInfo.processInfo.environment["DOCKAPP_TEST_DOCK_MENU"] == "1"))
struct DockMenuTests {
    private func children(of element: AXUIElement) -> [AXUIElement] {
        var value: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &value)
        return value as? [AXUIElement] ?? []
    }

    private func wait(for condition: () -> Bool) async throws -> Bool {
        for _ in 0..<40 {
            if condition() { return true }
            try await Task.sleep(for: .milliseconds(50))
        }
        return false
    }

    @Test func noticesTheContextMenuAndItsSubmenu() async throws {
        let service = DockService.shared
        let dock = try #require(service.findDockProcess())
        let list = try #require(children(of: AXUIElementCreateApplication(dock.processIdentifier)).first)
        // Running apps have a submenu, except the Finder, which is always first.
        let icon = try #require(children(of: list).dropFirst().first {
            var isRunning: CFTypeRef?
            AXUIElementCopyAttributeValue($0, "AXIsApplicationRunning" as CFString, &isRunning)
            return isRunning as? Bool == true
        })
        #expect(!service.isShowingMenu)

        AXUIElementPerformAction(icon, "AXShowMenu" as CFString)
        #expect(try await wait { service.isShowingMenu })
        let menu = try #require(children(of: icon).first)

        defer { AXUIElementPerformAction(menu, kAXCancelAction as CFString) }

        // The Dock fills the menu after showing it.
        var submenuItem: AXUIElement?
        _ = try await wait {
            submenuItem = children(of: menu).first { !children(of: $0).isEmpty }
            return submenuItem != nil
        }
        AXUIElementPerformAction(try #require(submenuItem), kAXPressAction as CFString)
        try await Task.sleep(for: .milliseconds(300))
        #expect(service.isShowingMenu)

        AXUIElementPerformAction(menu, kAXCancelAction as CFString)
        #expect(try await wait { !service.isShowingMenu })
    }
}
