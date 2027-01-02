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

    @Test func chooserTakesOverNewStatesOfTheSameWindows() throws {
        _ = NSApplication.shared
        func windows(minimized: Bool) -> [WindowInfo] {
            [WindowInfo(window: AXUIElementCreateApplication(900_013), name: "Window", size: CGSize(width: 800, height: 600),
                        isMinimized: minimized, isMain: !minimized)]
        }
        let controller = WindowChooserController(at: .zero, windows: windows(minimized: false), app: .current, callback: { _, _ in })
        defer { controller.close() }
        controller.applyWindows(windows(minimized: true), for: .current, at: .zero)
        let kinds = controller.chooserView?.subviews.compactMap { ($0 as? WindowControlButton)?.kind }
        #expect(kinds?.contains(.restore) == true)
    }
}

@MainActor
struct WindowListsTests {
    private static let window = WindowInfo(window: AXUIElementCreateApplication(900_014), name: "Window")
    private static let appItself = WindowInfo(window: AXUIElementCreateApplication(900_014), name: "App", isAppElement: true)

    private final class Requests: @unchecked Sendable {
        let gate = DispatchSemaphore(value: 0)
        private let lock = NSLock()
        private var answers: [[WindowInfo]?]
        private(set) var wereOnMainThread: [Bool] = []

        init(_ answers: [[WindowInfo]?]) { self.answers = answers }

        func answer() -> [WindowInfo]? {
            lock.withLock { wereOnMainThread.append(Thread.isMainThread) }
            gate.wait()
            return lock.withLock { answers.removeFirst() }
        }
    }

    private func wait(until condition: () -> Bool) async throws {
        for _ in 0..<200 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
        #expect(condition())
    }

    @Test func aSlowAppIsAskedOnceAndNotOnTheMainThread() async throws {
        let requests = Requests([[Self.window]])
        let lists = WindowLists { _ in requests.answer() }
        var updates = 0
        lists.onUpdate = { _, _ in updates += 1 }

        lists.refresh(.current)
        lists.refresh(.current)
        #expect(lists.isLoading(.current) && lists.lastKnown(for: .current) == nil)
        requests.gate.signal()
        try await wait { updates == 1 }

        #expect(requests.wereOnMainThread == [false])
        #expect(!lists.isLoading(.current))
        #expect(lists.lastKnown(for: .current)?.map(\.name) == ["Window"])
    }

    @Test func theOfferToQuitNeverComesFromAnOldList() async throws {
        let requests = Requests([[Self.window], [Self.appItself]])
        let lists = WindowLists { _ in requests.answer() }
        var updates: [Bool] = []
        lists.onUpdate = { _, windows in updates.append(windows[0].isAppElement) }

        for count in 1...2 {
            lists.refresh(.current)
            requests.gate.signal()
            try await wait { updates.count == count }
        }
        #expect(updates == [false, true])
        #expect(lists.lastKnown(for: .current) == nil)
    }

    @Test func anAppThatDoesNotAnswerKeepsItsKnownWindows() async throws {
        let requests = Requests([nil, [Self.window], nil])
        let lists = WindowLists { _ in requests.answer() }
        var updates: [Bool] = []
        lists.onUpdate = { _, windows in updates.append(windows[0].isAppElement) }

        for _ in 1...3 {
            lists.refresh(.current)
            requests.gate.signal()
            try await wait { !lists.isLoading(.current) }
        }
        #expect(updates == [true, false])
        #expect(lists.lastKnown(for: .current)?.map(\.name) == ["Window"])
    }
}
