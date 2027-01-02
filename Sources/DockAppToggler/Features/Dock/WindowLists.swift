import AppKit

/// Reads the windows of apps in the background and remembers them. A busy app can take seconds
/// to answer, and waiting for it on the main thread would freeze the chooser.
@MainActor
final class WindowLists {
    private var lists: [NSRunningApplication: [WindowInfo]] = [:]
    private var loading: Set<NSRunningApplication> = []
    private let load: @Sendable (NSRunningApplication) -> [WindowInfo]?
    var onUpdate: (NSRunningApplication, [WindowInfo]) -> Void = { _, _ in }

    /// - Parameter load: Returns nil if the app does not answer.
    init(load: @escaping @Sendable (NSRunningApplication) -> [WindowInfo]? = { AccessibilityService.windows(of: $0, timeout: 10) }) {
        self.load = load
    }

    func lastKnown(for app: NSRunningApplication) -> [WindowInfo]? { lists[app] }

    func isLoading(_ app: NSRunningApplication) -> Bool { loading.contains(app) }

    /// Calls `onUpdate` with the current windows. A request that is still running for the app is not repeated.
    func refresh(_ app: NSRunningApplication) {
        guard loading.insert(app).inserted else { return }
        DispatchQueue.global(qos: .userInteractive).async { [load] in
            let windows = load(app)
            DispatchQueue.main.async { self.finish(app, windows) }
        }
    }

    private func finish(_ app: NSRunningApplication, _ windows: [WindowInfo]?) {
        loading.remove(app)
        lists = lists.filter { !$0.key.isTerminated }
        guard let windows else {
            // A hung app can still be quit, unless its windows are known and already on display.
            if lists[app] == nil { onUpdate(app, [.appEntry(for: app)]) }
            return
        }
        // "No windows" offers to quit the app, so that must never come from an outdated list.
        lists[app] = windows.contains(where: \.isAppElement) ? nil : windows
        onUpdate(app, windows)
    }
}
