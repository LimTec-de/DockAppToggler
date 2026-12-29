import AppKit
import Testing
@testable import DockAppToggler

struct DimmingPlanTests {
    private func window(_ number: Int, active: Bool = false, x: CGFloat, width: CGFloat = 400) -> DimmingPlan.Window {
        .init(number: number, isActive: active, frame: NSRect(x: x, y: 0, width: width, height: 400))
    }

    private func plan(_ windows: DimmingPlan.Window...) -> DimmingPlan? {
        DimmingPlan(windows: windows, cornerRadius: 20)
    }

    @Test func darkensOnlyWindowsOfOtherAppsBehindTheActiveOnes() throws {
        let plan = try #require(plan(window(1, active: true, x: 0), window(2, active: true, x: 100), window(3, x: 1000)))
        #expect(plan.position == .below(2))
        #expect(plan.area.contains(CGPoint(x: 1200, y: 200)))
        // Neither the active app nor the desktop.
        #expect(!plan.area.contains(CGPoint(x: 200, y: 200)))
        #expect(!plan.area.contains(CGPoint(x: 800, y: 200)))
    }

    @Test func activeWindowBetweenOthersStaysBrightWhereItIsVisible() throws {
        // 2 covers the left half of 3, which covers the left half of 4.
        let plan = try #require(plan(window(1, active: true, x: 2000), window(2, x: 0),
                                     window(3, active: true, x: 200), window(4, x: 400)))
        #expect(plan.position == .below(1))
        #expect(plan.area.contains(CGPoint(x: 300, y: 200)))
        #expect(!plan.area.contains(CGPoint(x: 500, y: 200)))
        #expect(plan.area.contains(CGPoint(x: 700, y: 200)))
    }

    @Test func overlayGoesInFrontWhenAnotherAppsWindowIsOnTop() {
        #expect(plan(window(1, x: 0), window(2, active: true, x: 200))?.position == .above(1))
        #expect(plan(window(1, x: 0))?.position == .above(1))
    }

    @Test func overlappingInactiveWindowsAreDarkenedOnce() throws {
        let plan = try #require(plan(window(1, x: 0), window(2, x: 200)))
        #expect(plan.area.contains(CGPoint(x: 300, y: 200), using: .evenOdd))
    }

    @Test func roundedWindowCornersShowTheDesktop() throws {
        let plan = try #require(plan(window(1, x: 0)))
        #expect(!plan.area.contains(CGPoint(x: 1, y: 1)))
    }

    @Test func nothingToDarkenWithoutOtherWindows() {
        #expect(plan() == nil)
        #expect(plan(window(1, active: true, x: 0)) == nil)
    }
}
