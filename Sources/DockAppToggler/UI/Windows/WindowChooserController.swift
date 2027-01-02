import AppKit
import Carbon
import Cocoa
import ApplicationServices
import UserNotifications

/// A custom window controller that manages the window chooser interface
@MainActor
class WindowChooserController: NSWindowController {
    // Change chooserView access level to internal (default)
    var chooserView: WindowChooserView?
    
    // Keep other properties private
    private var app: NSRunningApplication
    private let dockAnchor: CGPoint
    private var visualEffectView: NSVisualEffectView?
    private var trackingArea: NSTrackingArea?
    private var isClosing: Bool = false
    private let callback: (AXUIElement, Bool) -> Void
    
    // Add dockService property
    private let dockService = DockService.shared
    
    // Alternative: Add a public method to get the topmost window
    var topmostWindow: AXUIElement? {
        return chooserView?.topmostWindow
    }
    
    private var isHandlingToggle = false
    
    // Add new properties
    private var isHistoryMenu = false
    private var menuTitle: String
    
    private var selectedWindow: WindowInfo?

    /// Set while the window is on its way to a new frame.
    private var glide: FrameGlide?
    private var glideTimer: Timer?

    /// Where the chooser is, or is about to arrive.
    var targetFrame: NSRect? { glide?.target ?? window?.frame }
    
    // Regular init for dock menu
    init(at point: CGPoint, 
         windows: [WindowInfo], 
         app: NSRunningApplication, 
         isHistory: Bool = false,  // Add default parameter
         callback: @escaping (AXUIElement, Bool) -> Void) {
        
        self.app = app
        self.dockAnchor = point
        self.callback = callback
        self.menuTitle = app.localizedName ?? "Unknown"
        self.isHistoryMenu = isHistory
        
        // Filter and sort windows before creating the view
        let filteredWindows = WindowChooserView.sortWindows(windows, app: app, isHistory: isHistory)
        
        super.init(window: nil)
        
        let contentRect = NSRect(
            x: 0,
            y: 0,
            width: Constants.UI.windowWidth,
            height: Constants.UI.windowHeight(for: filteredWindows.count) + arrowHeight
        )
        
        // Create window with proper type specifications
        let window = NSWindow(
            contentRect: contentRect,
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        
        // Configure window
        window.backgroundColor = NSColor.clear
        window.isOpaque = false
        window.hasShadow = true
        window.level = NSScreen.displaysHaveSeparateSpaces 
            ? NSWindow.Level.popUpMenu + 12  // Higher level for separate spaces
            : NSWindow.Level.popUpMenu + 12  // Regular level otherwise
        window.appearance = NSApp.effectiveAppearance
        
        // Configure window behavior for multiple spaces
        if NSScreen.displaysHaveSeparateSpaces {
            window.collectionBehavior = [.transient, .ignoresCycle, .canJoinAllSpaces]
        } else {
            window.collectionBehavior = [.transient, .ignoresCycle]
        }
        
        // Keep mouse-move delivery enabled so row highlighting can update
        // continuously while the chooser is visible.
        window.acceptsMouseMovedEvents = true
        
        self.window = window
        
        // First configure the window to set up visual effect view
        configureWindow()
        
        // Create and configure the chooser view
        let chooserView = WindowChooserView(
            windows: filteredWindows,  // Use filtered windows
            appName: app.localizedName ?? "Unknown",
            app: app,
            dockAnchor: point,
            isHistory: isHistory,
            callback: callback
        )
        
        // Add chooser view to the visual effect view instead of window's content view
        if let visualEffect = self.visualEffectView {
            embed(chooserView, in: visualEffect)
        }
        
        self.chooserView = chooserView
        
        // Set up tracking area and animate
        setupTrackingArea()
        //animateAppearance()
        
        // Get the screen containing the point
        let pointScreen = dockService.getScreenContainingPoint(point) ?? NSScreen.main ?? NSScreen.screens.first!
        
        // Position window for history menu
        if isHistory {
            // Calculate position on the current screen
            let screenWidth = pointScreen.frame.width
            let screenHeight = pointScreen.frame.height
            
            // Center horizontally on the current screen
            let adjustedX = pointScreen.frame.minX + (screenWidth - contentRect.width) / 2
            
            // Position vertically - centered with slight upward offset
            let adjustedY = pointScreen.frame.minY + (screenHeight - contentRect.height) / 2 + 100
            
            window.setFrameOrigin(NSPoint(x: adjustedX, y: adjustedY))
        } else {
            window.setFrame(dockFrame(size: contentRect.size, anchor: point), display: false)
        }
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    private func configureWindow() {
        guard let window = window else { return }
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = true
        
        // Set appropriate window level based on whether displays have separate spaces
        window.level = NSScreen.displaysHaveSeparateSpaces 
            ? NSWindow.Level.popUpMenu + 12  // Higher level for separate spaces
            : NSWindow.Level.popUpMenu + 12  // Regular level otherwise
            
        window.appearance = NSApp.effectiveAppearance
        
        // Configure window behavior for multiple spaces
        if NSScreen.displaysHaveSeparateSpaces {
            window.collectionBehavior = [.transient, .ignoresCycle, .canJoinAllSpaces]
        } else {
            window.collectionBehavior = [.transient, .ignoresCycle]
        }
        
        // Keep mouse-move delivery enabled so row highlighting can update
        // continuously while the chooser is visible.
        window.acceptsMouseMovedEvents = true
        window.allowsToolTipsWhenApplicationIsInactive = true
        
        let containerView = NSView(frame: window.contentView!.bounds)
        let visualEffect = BubbleVisualEffectView(frame: containerView.bounds)
        visualEffect.showsArrow = arrowHeight > 0
        visualEffect.autoresizingMask = [.width, .height]
        
        window.contentView = containerView
        containerView.addSubview(visualEffect)
        
        self.visualEffectView = visualEffect
    }
    
    /// The arrow points down, which only fits a Dock at the bottom.
    private var arrowHeight: CGFloat {
        !isHistoryMenu && dockService.geometry.edge == .bottom ? Constants.UI.arrowHeight : 0
    }

    private func embed(_ chooserView: WindowChooserView, in container: NSView) {
        chooserView.frame = container.bounds
        chooserView.autoresizingMask = [.width, .height]
        container.addSubview(chooserView)
    }

    private func setupTrackingArea() {
        guard let window = window, let contentView = window.contentView else { return }
        
        // Only track mouse enter/exit events, not movement
        trackingArea = NSTrackingArea(
            rect: contentView.bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        
        contentView.addTrackingArea(trackingArea!)
    }
    
    private func animateAppearance() {
        guard let window = window else { return }
        window.alphaValue = 0
        window.level = NSWindow.Level.popUpMenu + 12
        window.orderFront(nil)
        
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Constants.UI.animationDuration
            window.animator().alphaValue = 1
        }
    }
    
    override func close() {
        guard !isClosing else { return }
        isClosing = true
        
        // Remove tracking area and event monitors immediately
        cleanup()
        
        // Close window immediately without animation
        window?.close()
        finishClosing()
    }
    
    @MainActor private func cleanup() {
        chooserView?.cleanup()
        chooserView = nil
        
        // Remove tracking area
        if let trackingArea = trackingArea,
           let contentView = window?.contentView {
            contentView.removeTrackingArea(trackingArea)
        }
        trackingArea = nil

        
        
        // Clean up view hierarchy immediately
        if let window = window {
            window.contentView?.subviews.forEach { view in
                view.trackingAreas.forEach { area in
                    view.removeTrackingArea(area)
                }
                view.removeFromSuperview()
            }
            
            window.contentView = nil
            window.delegate = nil
        }
    }
    
    @MainActor func prepareForReuse() {
        cleanup()
    }
    
    @MainActor private func finishClosing() {
        cleanup()
        
        // Clear window reference
        

        window?.close()
        window = nil
        stopGlide()
        
        // Clear other properties
        trackingArea = nil
        visualEffectView = nil
        isClosing = false
        
        // Force a cleanup cycle
        autoreleasepool {
            // Clear graphics memory
            CATransaction.begin()
            CATransaction.flush()
            CATransaction.commit()
        }
        
        // Post notification that window chooser is closed
        NotificationCenter.default.post(name: NSNotification.Name("WindowChooserDidClose"), object: self)
    }
    
    deinit {
        // Remove observer
        NotificationCenter.default.removeObserver(self)
        
        // Ensure cleanup runs on main thread synchronously
        if !Thread.isMainThread {
            _ = DispatchQueue.main.sync {
                Task { @MainActor in
                    cleanup()
                }
            }
        }
    }
    
    private func dockFrame(size: NSSize, anchor: NSPoint) -> NSRect {
        let screen = dockService.getScreenContainingPoint(anchor) ?? NSScreen.main ?? NSScreen.screens.first!
        return dockService.geometry.chooserFrame(size: size, anchor: anchor, within: screen.visibleFrame)
    }

    func updateWindowSize(to contentHeight: CGFloat) {
        let height = contentHeight + arrowHeight
        guard let current = targetFrame, abs(current.height - height) > 1 else { return }
        
        glide(to: NSRect(
            x: current.origin.x,
            // Grow upward from a Dock at the bottom, otherwise stay centered on the icon.
            y: !isHistoryMenu && dockService.geometry.edge != .bottom
                ? current.midY - height / 2
                : current.origin.y,
            width: Constants.UI.windowWidth,
            height: height
        ))
    }

    /// Lets a visible chooser flow to its new place, so moving along the Dock does not make it jump.
    private func glide(to frame: NSRect) {
        guard let window, frame != targetFrame else { return }
        guard window.isVisible, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            window.setFrame(frame, display: true)
            return
        }
        guard glide == nil else {
            glide?.redirect(to: frame)
            return
        }
        glide = FrameGlide(from: window.frame, to: frame)
        var lastStep = ProcessInfo.processInfo.systemUptime
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] timer in
            guard let self else { return timer.invalidate() }
            MainActor.assumeIsolated {
                let now = ProcessInfo.processInfo.systemUptime
                self.advanceGlide(by: now - lastStep)
                lastStep = now
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        glideTimer = timer
    }

    private func advanceGlide(by elapsed: TimeInterval) {
        guard let window, let frame = glide?.advance(by: elapsed) else { return }
        window.setFrame(frame, display: true)
        if frame == glide?.target {
            stopGlide()
            chooserView?.syncHoverToCurrentMouseLocation()
        }
    }

    private func stopGlide() {
        glideTimer?.invalidate()
        glideTimer = nil
        glide = nil
    }

    func updateWindows(_ windows: [WindowInfo], for app: NSRunningApplication, at point: CGPoint) {
        // Ensure window level and ordering
        window?.level = NSWindow.Level.popUpMenu + 2
        window?.orderFront(nil)

        applyWindows(windows, for: app, at: point)
        updatePosition(point)

        DispatchQueue.main.async { [weak self] in
            self?.chooserView?.syncHoverToCurrentMouseLocation()
        }
    }

    /// Updates rows and size without ordering or moving the chooser window.
    func applyWindows(_ windows: [WindowInfo], for app: NSRunningApplication, at point: CGPoint) {
        let appChanged = self.app.processIdentifier != app.processIdentifier
        self.app = app

        // The chooser view is bound to a single NSRunningApplication via a `let`,
        // so reusing it across apps would leave it filtering/showing the wrong
        // app's windows. When the app changes, swap in a fresh view but keep
        // the surrounding NSWindow alive so it can simply slide to the new
        // dock-icon position instead of close + reopen.
        if appChanged, let existingView = chooserView {
            existingView.cleanup()
            existingView.removeFromSuperview()
            chooserView = nil
        }

        if let existingView = chooserView {
            let currentWindows = existingView.options
            let sortedIncomingWindows = WindowChooserView.sortWindows(windows, app: app, isHistory: false)
            let windowsChanged = currentWindows.count != sortedIncomingWindows.count ||
                zip(currentWindows, sortedIncomingWindows).contains { current, updated in
                    current.cgWindowID != updated.cgWindowID ||
                    current.name != updated.name ||
                    current.isAppElement != updated.isAppElement
                }

            if windowsChanged {
                existingView.updateWindows(windows, forceNormalMode: true)
            } else {
                existingView.updateStates(from: sortedIncomingWindows)
            }
        } else {
            let newView = WindowChooserView(
                windows: windows,
                appName: app.localizedName ?? "Unknown",
                app: app,
                dockAnchor: point,
                isHistory: false,
                callback: callback
            )

            if let containerView = window?.contentView?.subviews.first {
                embed(newView, in: containerView)
            }

            chooserView = newView
        }

        // The view leaves out windows that are too small to list.
        if let count = chooserView?.options.count {
            updateWindowSize(to: Constants.UI.windowHeight(for: count))
        }
    }

    func updatePosition(_ dockAnchor: CGPoint) {
        guard let window = window else { return }
        
        // Ensure window stays above previews
        window.level = NSWindow.Level.popUpMenu + 12  // Higher than thumbnail's level of +9
        window.collectionBehavior = [.transient, .ignoresCycle, .canJoinAllSpaces]
        window.hidesOnDeactivate = false
        window.canHide = false
        window.orderFront(nil)
        
        if let size = targetFrame?.size {
            glide(to: dockFrame(size: size, anchor: dockAnchor))
        }
        window.alphaValue = 1.0

        DispatchQueue.main.async { [weak self] in
            self?.chooserView?.syncHoverToCurrentMouseLocation()
        }
    }

    func refreshMenu(force: Bool = false) {
        if let windows = chooserView?.options {
            if force || needsWindowUpdate(windows: windows) {
                // Update content without recreating window
                chooserView?.updateWindows(windows, forceNormalMode: true)  // Force normal mode
                
                // Update window size
                let newHeight = Constants.UI.windowHeight(for: windows.count)
                updateWindowSize(to: newHeight)
            }
        }
    }
    
    func needsWindowUpdate(windows: [WindowInfo]) -> Bool {
        // Compare current windows with new windows
        guard let currentWindows = chooserView?.options else { return true }
        
        if currentWindows.count != windows.count { return true }
        
        // Compare window IDs only - skip minimized state check for performance
        for (current, new) in zip(currentWindows, windows) {
            if current.cgWindowID != new.cgWindowID { return true }
        }
        
        return false
    }
    
    private func handleAppToggle(_ bundleIdentifier: String) {
        // Prevent multiple simultaneous toggles
        guard !isHandlingToggle else { return }
        isHandlingToggle = true
        
        // First close the window immediately
        close()
        
        // Then handle the app toggle
        Task {
            do {
                try await dockService.toggleApp(bundleIdentifier)
                
                // Add a delay to allow window state to update
                try? await Task.sleep(nanoseconds: 100_000_000) // 0.1 seconds
                
                // Update window states
                await MainActor.run {
                    updateWindowStates()
                }
            } catch {
                // Show error notification after a short delay to ensure window is closed
                try? await Task.sleep(nanoseconds: 500_000_000) // 0.5 seconds
                await MainActor.run {
                    showErrorNotification(error.localizedDescription)
                }
                Logger.error("Failed to toggle app: \(error)")
            }
            
            isHandlingToggle = false
        }
    }
    
    private func updateWindowStates() {
        // Get fresh window list
        let updatedWindows = AccessibilityService.shared.listApplicationWindows(for: app)
        
        // Update window states in chooser view
        chooserView?.updateWindows(updatedWindows)
        
        // If all windows are minimized, close the menu
        if updatedWindows.allSatisfy({ windowInfo in
            var minimizedValue: AnyObject?
            return AXUIElementCopyAttributeValue(windowInfo.window, kAXMinimizedAttribute as CFString, &minimizedValue) == .success &&
                   (minimizedValue as? Bool == true)
        }) {
            close()
        }
    }
    
    private func showErrorNotification(_ message: String) {
        let content = UNMutableNotificationContent()
        content.title = "DockAppToggler"
        content.body = message
        
        let request = UNNotificationRequest(
            identifier: UUID().uuidString,
            content: content,
            trigger: nil
        )
        
        UNUserNotificationCenter.current().add(request) { error in
            if let error = error {
                Logger.error("Failed to show notification: \(error)")
            }
        }
    }
    
    private func refreshMenuState() {
        // Get fresh window list
        let updatedWindows = AccessibilityService.shared.listApplicationWindows(for: app)
        
        // Update window chooser view with new windows
        chooserView?.updateWindows(updatedWindows)
        
        // If all windows are minimized, close the menu
        let allMinimized = updatedWindows.allSatisfy { windowInfo in
            var minimizedValue: AnyObject?
            return AXUIElementCopyAttributeValue(windowInfo.window, kAXMinimizedAttribute as CFString, &minimizedValue) == .success &&
                   (minimizedValue as? Bool == true)
        }
        
        if allMinimized {
            close()
        }
    }
    
    func highlightWindow(_ window: WindowInfo) {
        selectedWindow = window
        // Update UI to highlight the selected window
        chooserView?.setNeedsDisplay(chooserView?.bounds ?? .zero)
    }
    
    func showChooser(mode: WindowChooserMode = .normal) {
        // Reset the view state before showing
        if let chooserView = window?.contentView as? WindowChooserView {
            chooserView.configureForMode(mode)
        }
        
        guard let window = self.window else { return }
        
        // Ensure proper window level and behavior
        window.level = NSWindow.Level.popUpMenu + 12  // Higher than thumbnail's level of +9
        window.collectionBehavior = [.transient, .ignoresCycle, .canJoinAllSpaces]
        window.hidesOnDeactivate = false
        window.canHide = false
        
        // Show the window chooser UI
        // Get the screen containing the mouse cursor position
        let mouseLocation = NSEvent.mouseLocation
        let screen = dockService.getScreenContainingPoint(mouseLocation) ?? NSScreen.main ?? NSScreen.screens.first!
        let frame = NSRect(
            x: (screen.frame.width - window.frame.width) / 2 + screen.frame.minX,
            y: (screen.frame.height - window.frame.height) / 2 + screen.frame.minY + 200,
            width: window.frame.width,
            height: window.frame.height
        )
        window.setFrame(frame, display: true)
        window.orderFront(nil)
    }
    
    override func windowDidLoad() {
        super.windowDidLoad()
        
        // Configure window
        window?.isMovableByWindowBackground = true
        window?.level = NSWindow.Level.popUpMenu + 12  // Higher than thumbnail's level of +9
        window?.backgroundColor = .clear
        
        // Set style mask to allow becoming key window
        window?.styleMask.insert(.titled)  // This allows the window to become key
        window?.acceptsMouseMovedEvents = true
        
        // Position window appropriately - use current mouse location to determine screen
        let mouseLocation = NSEvent.mouseLocation
        let screen = dockService.getScreenContainingPoint(mouseLocation) ?? 
                     dockService.getScreenContainingPoint(dockAnchor) ??
                     NSScreen.main ?? 
                     NSScreen.screens.first!
        
        let screenFrame = screen.frame
        let windowFrame = window?.frame ?? .zero
        let x = (screenFrame.width - windowFrame.width) / 2 + screenFrame.minX
        let y = (screenFrame.height - windowFrame.height) / 2 + screenFrame.minY
        window?.setFrameOrigin(NSPoint(x: x, y: y))
    }
    
    override func showWindow(_ sender: Any?) {
        super.showWindow(sender)
        
        // Ensure window is visible on all spaces if needed
        if NSScreen.displaysHaveSeparateSpaces, let window = window {
            MultiDisplayManager.shared.ensureWindowVisibleOnAllSpaces(window)
            Logger.debug("Ensuring window chooser is visible on all spaces")
        }
        
        // Animate appearance
        animateAppearance()
    }
} 
