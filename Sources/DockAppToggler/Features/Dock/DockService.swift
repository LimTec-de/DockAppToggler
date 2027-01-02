import AppKit
import Carbon

// MARK: - Live Dock settings

// The preferences of com.apple.dock can lag behind for minutes after a change.
@_silgen_name("CoreDockGetAutoHideEnabled")
private func CoreDockGetAutoHideEnabled() -> Bool
@_silgen_name("CoreDockGetTileSize")
private func CoreDockGetTileSize() -> Float
@_silgen_name("CoreDockIsMagnificationEnabled")
private func CoreDockIsMagnificationEnabled() -> Bool
@_silgen_name("CoreDockGetMagnificationSize")
private func CoreDockGetMagnificationSize() -> Float
@_silgen_name("CoreDockGetOrientationAndPinning")
private func CoreDockGetOrientationAndPinning(_ orientation: UnsafeMutablePointer<Int32>, _ pinning: UnsafeMutablePointer<Int32>)

// MARK: - Dock Service

@MainActor
class DockService {
    static let shared = DockService()
    private let workspace = NSWorkspace.shared
    private var cachedDockProcess: NSRunningApplication?
    
    private init() {}
    
    private let timeout: TimeInterval = 3.0 // 3 second timeout
    
    var isDockAutohidden: Bool { CoreDockGetAutoHideEnabled() }

    var geometry: DockGeometry {
        var orientation: Int32 = 0
        var pinning: Int32 = 0
        CoreDockGetOrientationAndPinning(&orientation, &pinning)
        let edge: DockEdge = switch orientation {
        case 3: .left
        case 4: .right
        default: .bottom
        }
        let tileSize = Self.points(CoreDockGetTileSize())
        let magnifiedSize = Self.points(CoreDockGetMagnificationSize())
        return DockGeometry(
            edge: edge,
            tileSize: tileSize,
            magnifiedSize: CoreDockIsMagnificationEnabled() && magnifiedSize > tileSize ? magnifiedSize : nil
        )
    }

    /// The Dock reports sizes as a fraction of its range from 16 to 128 points.
    private static func points(_ fraction: Float) -> CGFloat {
        16 + CGFloat(fraction) * 112
    }

    /// Whether the Dock's icons can move right now because of the pointer.
    var movesUnderPointer: Bool {
        let geometry = geometry
        guard isDockAutohidden || geometry.magnifiedSize != nil else { return false }
        return isNearDock(NSEvent.mouseLocation, geometry: geometry)
    }

    // Get screen containing the dock
    func getScreenWithDock() -> NSScreen? {
        let edge = geometry.edge
        
        // For left/right orientations, dock is typically on the leftmost/rightmost screen
        if edge == .left {
            return NSScreen.screens.min(by: { $0.frame.minX < $1.frame.minX })
        } else if edge == .right {
            return NSScreen.screens.max(by: { $0.frame.maxX < $1.frame.maxX })
        }
        
        // For bottom orientation (default), dock is typically on the main screen
        return NSScreen.main ?? NSScreen.screens.first
    }
    
    // Get screen containing a specific point
    func getScreenContainingPoint(_ point: CGPoint) -> NSScreen? {
        return NSScreen.screens.first { NSPointInRect(point, $0.frame) }
    }
    
    func findDockProcess() -> NSRunningApplication? {
        // The Dock only changes when it is relaunched.
        if let cachedDockProcess, !cachedDockProcess.isTerminated {
            return cachedDockProcess
        }
        cachedDockProcess = workspace.runningApplications.first(where: { $0.bundleIdentifier == Constants.Identifiers.dockBundleID })
        return cachedDockProcess
    }

    /// Whether the Dock shows a menu of its own, such as the context menu of an icon.
    var isShowingMenu: Bool {
        guard let dock = findDockProcess() else { return false }
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(AXUIElementCreateApplication(dock.processIdentifier),
                                            kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() else { return false }
        var role: CFTypeRef?
        AXUIElementCopyAttributeValue(focused as! AXUIElement, kAXRoleAttribute as CFString, &role)
        // The focus is on the menu itself or on one of its items.
        return [kAXMenuRole, kAXMenuItemRole].contains(role as? String)
    }

    /// Takes a point in event coordinates (origin top left).
    func isPointNearDockArea(_ point: CGPoint) -> Bool {
        isNearDock(NSScreen.appKitPoint(fromEvent: point), geometry: geometry)
    }

    private func isNearDock(_ point: NSPoint, geometry: DockGeometry) -> Bool {
        guard let screen = getScreenContainingPoint(point) else { return false }
        return geometry.distance(of: point, fromEdgeOf: screen.frame) <= geometry.bandDepth
    }

    /// Frame of a Dock item in AppKit screen coordinates.
    func frame(of element: AXUIElement) -> NSRect? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, "AXFrame" as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var frame = CGRect.zero
        guard AXValueGetValue(value as! AXValue, .cgRect, &frame) else { return nil }
        return NSScreen.appKitRect(fromEvent: frame)
    }

    /// The Dock item that belongs to a running app.
    func dockItem(for app: NSRunningApplication) -> AXUIElement? {
        guard let dock = findDockProcess() else { return nil }
        let lists = children(of: AXUIElementCreateApplication(dock.processIdentifier))
        let items = lists.flatMap(children(of:)).compactMap { item -> (element: AXUIElement, url: URL)? in
            var url: CFTypeRef?
            guard AXUIElementCopyAttributeValue(item, Constants.Accessibility.urlKey, &url) == .success,
                  let url = url as? URL else { return nil }
            return (item, url)
        }
        // Copies of an app share the bundle identifier, so the exact path wins.
        let path = app.bundleURL?.standardizedFileURL.path
        return (items.first { $0.url.standardizedFileURL.path == path }
            ?? items.first { findRunningApp(for: $0.url) == app })?.element
    }

    var isPointerOnDock: Bool {
        guard let dock = findDockProcess() else { return false }
        return children(of: AXUIElementCreateApplication(dock.processIdentifier))
            .compactMap(frame(of:)).contains { $0.contains(NSEvent.mouseLocation) }
    }

    private func children(of element: AXUIElement) -> [AXUIElement] {
        var value: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &value)
        return value as? [AXUIElement] ?? []
    }

    func findAppUnderMouse() -> (app: NSRunningApplication, url: URL, dockAnchor: NSPoint)? {
        CGEvent(source: nil).flatMap { findAppUnderCursor(at: $0.location) }
    }

    /// Takes a point in event coordinates (origin top left).
    func findAppUnderCursor(at point: CGPoint) -> (app: NSRunningApplication, url: URL, dockAnchor: NSPoint)? {
        // Early return if point is not near dock
        guard isPointNearDockArea(point),
              let screen = getScreenContainingPoint(NSScreen.appKitPoint(fromEvent: point)) else {
            return nil
        }

        let systemWide = AXUIElementCreateSystemWide()
        var elementUntyped: AXUIElement?
        
        guard AXUIElementCopyElementAtPosition(systemWide, Float(point.x), Float(point.y), &elementUntyped) == .success,
              let element = elementUntyped else {
            return nil
        }
        
        var pid: pid_t = 0
        guard AXUIElementGetPid(element, &pid) == .success,
              let dockApp = findDockProcess(),
              pid == dockApp.processIdentifier else {
            return nil
        }
        
        // Get URL attribute
        var urlUntyped: CFTypeRef?
        let urlResult = AXUIElementCopyAttributeValue(element, Constants.Accessibility.urlKey, &urlUntyped)
        
        if urlResult == .success,
           let urlRef = urlUntyped as? NSURL,
           let url = urlRef as URL? {
            
            // Find the corresponding running application
            if let app = findRunningApp(for: url), let icon = frame(of: element) {
                return (app: app, url: url, dockAnchor: geometry.anchor(forIcon: icon, on: screen.frame))
            }
        }
        
        return nil
    }
    
    private func findRunningApp(for url: URL) -> NSRunningApplication? {
        // First try standard bundle ID matching
        if let bundle = Bundle(url: url),
           let bundleId = bundle.bundleIdentifier,
           let app = workspace.runningApplications.first(where: { $0.bundleIdentifier == bundleId }) {
            return app
        }
        
        // Handle Wine applications
        if url.path.lowercased().hasSuffix(".exe") {
            let baseExeName = url.deletingPathExtension().lastPathComponent.lowercased()
            
            // Try exact name matches first
            if let exactMatch = workspace.runningApplications.first(where: { app in
                guard let processName = app.localizedName?.lowercased(),
                      app.activationPolicy == .regular else {
                    return false
                }
                return processName == baseExeName
            }) {
                return exactMatch
            }
            
            // Then try partial matches
            return workspace.runningApplications.first(where: { app in
                guard let processName = app.localizedName?.lowercased(),
                      app.activationPolicy == .regular else {
                    return false
                }
                return processName.contains(baseExeName) || processName.contains("wine")
            })
        }
        
        return nil
    }
    
    func performDockIconAction(app: NSRunningApplication, clickCount: Int64) -> Bool {
        // Always return false for right-clicks to let the Dock handle them
        if clickCount < 0 {
            Logger.info("Right-click detected, letting Dock handle it: \(app.localizedName ?? "Unknown")")
            return false
        }
        
        // Don't handle the click if the app is not active
        if !app.isActive {
            Logger.info("App not active, letting Dock handle click: \(app.localizedName ?? "Unknown")")
            return false
        }
        
        if clickCount == 2 {
            Logger.info("Double-click detected, terminating app: \(app.localizedName ?? "Unknown")")
            return app.terminate()
        } else {
            Logger.info("Single-click detected, hiding app: \(app.localizedName ?? "Unknown")")
            return app.hide()
        }
    }
    
    func toggleApp(_ bundleIdentifier: String) async throws {
        // Get app reference on main actor
        guard let app = workspace.runningApplications.first(where: { $0.bundleIdentifier == bundleIdentifier }) else {
            throw DockServiceError.appNotFound
        }
        
        // Create a task with timeout
        try await withThrowingTaskGroup(of: Void.self) { group in
            // Add timeout task
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(2.0 * 1_000_000_000))
                throw DockServiceError.timeout
            }
            
            // Add toggle task
            group.addTask { [app] in
                if app.isActive {
                    Logger.debug("Hiding app: \(app.localizedName ?? bundleIdentifier)")
                    if !app.hide() {
                        throw DockServiceError.operationFailed
                    }
                } else {
                    Logger.debug("Activating app: \(app.localizedName ?? bundleIdentifier)")
                    if !app.activate(options: [.activateIgnoringOtherApps]) {
                        throw DockServiceError.operationFailed
                    }
                }
            }
            
            // Wait for first completion or error
            do {
                _ = try await group.next()
                group.cancelAll()
            } catch {
                group.cancelAll()
                Logger.error("App toggle failed: \(error)")
                throw error
            }
        }
    }
    
    private func withTimeout<T: Sendable>(_ timeout: TimeInterval = 3.0, operation: @Sendable @escaping () async throws -> T) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            let operation = operation
            
            // Main operation task
            group.addTask { @Sendable in
                try await operation()
            }
            
            // Timeout task
            group.addTask { @Sendable in
                try await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                Logger.warning("Operation timed out after \(timeout) seconds")
                throw DockServiceError.timeout
            }
            
            // Wait for first completion
            do {
                guard let result = try await group.next() else {
                    throw DockServiceError.unknown
                }
                group.cancelAll()
                return result
            } catch {
                group.cancelAll()
                throw error
            }
        }
    }
    
    // Add method to reset tracking state
    func resetDockTracking() {
        // Force the Dock to reset its tracking state
        if let dockApp = findDockProcess() {
            let pid = dockApp.processIdentifier
            let axElement = AXUIElementCreateApplication(pid)
            
            // Send a notification to reset tracking
            var value: CFTypeRef?  // Make this optional
            if AXUIElementCopyAttributeValue(axElement, "AXFocused" as CFString, &value) == .success {
                AXUIElementSetAttributeValue(axElement, "AXFocused" as CFString, true as CFTypeRef)
                AXUIElementSetAttributeValue(axElement, "AXFocused" as CFString, false as CFTypeRef)
            }
        }
    }
    
    enum DockServiceError: Error {
        case timeout
        case appNotFound
        case operationFailed
        case unknown
    }
}

// Add Task timeout extension
extension Task where Success == Never, Failure == Never {
    static func timeout(seconds: TimeInterval) async throws {
        try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }
}
