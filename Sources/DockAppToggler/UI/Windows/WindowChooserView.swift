import AppKit

// Add at the top of the file, before the class declaration
protocol WindowChooserViewDelegate: AnyObject {
    func windowChooserView(_ view: WindowChooserView, didSelectItem item: WindowInfo)
}

/// A custom view that displays a list of windows as buttons with hover effects
/// A custom view that displays a list of windows as buttons with hover effects
class WindowChooserView: NSView {
    // Change from private to internal
    var options: [WindowInfo] = []
    private var callback: ((AXUIElement, Bool) -> Void)?
    private var buttons: [WindowRowButton] = []
    private var hideButtons: [WindowControlButton] = []
    private var closeButtons: [WindowControlButton] = []
    private var sideButtons: [NSButton] = []
    private var rowIcons: [NSImageView] = []
    private let headerIcon = NSImageView()
    private var titleField: NSTextField!
    private let targetApp: NSRunningApplication
    private var lastMaximizeClickTime: TimeInterval = 0
    private let doubleClickInterval: TimeInterval = 0.3
    internal var topmostWindow: AXUIElement?
    private var lastClickTime: TimeInterval = 0
    // Add property to store dock icon center
    private let dockAnchor: NSPoint
    // Add new property to store thumbnail view
    internal var thumbnailView: WindowThumbnailView?
    // Change from let to var
    private var isHistoryMode: Bool
    // Add new properties for icon image view and minimize/maximize buttons
    private var iconImageView: NSImageView?
    private var minimizeButton: NSButton?
    private var maximizeButton: NSButton?
    private var hoverBackgroundView: NSView?
    private weak var lastHoverRelativeButton: NSButton?
    private var hoveredButtonTag: Int?
    private var lastScheduledThumbnailTag: Int?
    private var pendingThumbnailHoverWorkItem: DispatchWorkItem?
    private var minimizedStateByTag: [Int: Bool] = [:]
    private var mouseMoveTrackingArea: NSTrackingArea?
    private var hoverSequenceNumber: UInt64 = 0
    /// Last time `mouseMoved` arrived at this view. Used to detect when
    /// AppKit / WindowServer stop delivering events for noticeably long
    /// gaps, which is the only way we can tell if the perceived hover-lag
    /// lives upstream of our processing (= 0–1 ms in the existing logs).
    private var lastMouseMovedAt: TimeInterval = 0
    
    // Change from private to internal
    var selectedIndex: Int = 0
    
    // Add near other properties
    weak var delegate: WindowChooserViewDelegate?
    
    override var acceptsFirstResponder: Bool { true }
    /// Rows are laid out from the top.
    override var isFlipped: Bool { true }

    override func updateTrackingAreas() {
        if let mouseMoveTrackingArea {
            removeTrackingArea(mouseMoveTrackingArea)
        }

        let trackingArea = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(trackingArea)
        mouseMoveTrackingArea = trackingArea

        super.updateTrackingAreas()

        if let hoveredButtonTag,
           let button = buttons.first(where: { $0.tag == hoveredButtonTag }) {
            updateHoverBackground(for: button)
        } else if hoverBackgroundView != nil {
            clearHoverEffect()
        }
    }

    override func mouseMoved(with event: NSEvent) {
        let now = ProcessInfo.processInfo.systemUptime
        if lastMouseMovedAt > 0 {
            let gapMs = (now - lastMouseMovedAt) * 1000
            // Only log when the chooser was really starved of events. 250 ms
            // is well above the natural mouse-move cadence (16 ms / frame),
            // so anything we log here is a genuine event-delivery stall.
            if gapMs > 250 {
                Logger.perf("hover", "mouseMoved arrived after silence gap_ms=\(Int(gapMs))")
            }
        }
        lastMouseMovedAt = now
        super.mouseMoved(with: event)
        updateHoverForCurrentMouseLocation()
    }

    override func mouseEntered(with event: NSEvent) {
        Logger.perf("hover", "mouseEntered chooser-view")
        lastMouseMovedAt = ProcessInfo.processInfo.systemUptime
        super.mouseEntered(with: event)
        updateHoverForCurrentMouseLocation()
    }

    override func mouseExited(with event: NSEvent) {
        Logger.perf("hover", "mouseExited chooser-view")
        lastMouseMovedAt = 0
        super.mouseExited(with: event)
    }
    
    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 48: // Tab key
            if event.modifierFlags.contains(.shift) {
                selectPreviousItem()
            } else {
                selectNextItem()
            }
        case 36: // Return/Enter key
            selectCurrentItem()
        case 53: // Escape key
            window?.close()
        default:
            super.keyDown(with: event)
        }
    }
    
    // Change from instance method to static method
    static func sortWindows(_ windows: [WindowInfo], app: NSRunningApplication, isHistory: Bool = false) -> [WindowInfo] {
        Logger.debug("Filtering windows - Initial count: \(windows.count)")
        
        // First filter out small windows
        let filteredWindows = windows.filter { windowInfo in
            // Always include app elements
            if windowInfo.isAppElement {
                return true
            }
            
            // For regular windows, check size
            var pid: pid_t = 0
            if AXUIElementGetPid(windowInfo.window, &pid) == .success {
                var sizeValue: AnyObject?
                var size = CGSize.zero
                
                if AXUIElementCopyAttributeValue(windowInfo.window, kAXSizeAttribute as CFString, &sizeValue) == .success,
                   CFGetTypeID(sizeValue as CFTypeRef) == AXValueGetTypeID() {
                    // Safely convert AnyObject to AXValue
                    let sizeRef = sizeValue as! AXValue
                    AXValueGetValue(sizeRef, .cgSize, &size)
                    
                    // Filter out windows smaller than 200x200
                    let isValidSize = size.width >= 200 && size.height >= 200
                    if !isValidSize {
                        Logger.debug("Filtering out window due to size: \(windowInfo.name) (\(size.width) x \(size.height))")
                    }
                    return isValidSize
                }
            }
            
            // For CGWindows, check their size directly
            if let cgWindowID = windowInfo.cgWindowID,
               let windowList = CGWindowListCopyWindowInfo([.optionIncludingWindow], cgWindowID) as? [[CFString: Any]],
               let windowInfo = windowList.first,
               let bounds = windowInfo[kCGWindowBounds] as? [String: CGFloat] {
                let width = bounds["Width"] ?? 0
                let height = bounds["Height"] ?? 0
                
                // Filter out windows smaller than 200x200
                let isValidSize = width >= 200 && height >= 200
                if !isValidSize {
                    let windowName = windowInfo[kCGWindowName as CFString] as? String ?? "Unknown"
                    Logger.debug("Filtering out CGWindow due to size: \(windowName) (\(width) x \(height))")
                }
                return isValidSize
            }
            
            return false
        }
        
        Logger.debug("Windows after size filtering: \(filteredWindows.count)")
        
        // Get recent windows for this app
        let recentWindows = WindowHistory.shared.getRecentWindows(for: app.bundleIdentifier ?? "")
        let recentWindowIds = Set(recentWindows.compactMap { $0.cgWindowID })
        
        // Sort windows based on history mode
        if isHistory {
            // In history mode, sort purely by recency (newest first)
            return filteredWindows.sorted { win1, win2 in
                // Get indices from recent windows list for sorting
                let index1 = recentWindows.firstIndex { $0.cgWindowID == win1.cgWindowID } ?? Int.max
                let index2 = recentWindows.firstIndex { $0.cgWindowID == win2.cgWindowID } ?? Int.max
                return index1 < index2
            }
        } else {
            // In normal mode, sort with recent ones first, then alphabetically
            return filteredWindows.sorted { win1, win2 in
                let isRecent1 = recentWindowIds.contains(win1.cgWindowID ?? 0)
                let isRecent2 = recentWindowIds.contains(win2.cgWindowID ?? 0)
                
                if isRecent1 != isRecent2 {
                    return isRecent1
                }
                
                return win1.name.localizedCaseInsensitiveCompare(win2.name) == .orderedAscending
            }
        }
    }
    
    init(windows: [WindowInfo], appName: String, app: NSRunningApplication, dockAnchor: NSPoint, isHistory: Bool = false, callback: @escaping (AXUIElement, Bool) -> Void) {
        // Store history mode
        self.isHistoryMode = isHistory
        
        Logger.debug("WindowChooserView init - Initial windows count: \(windows.count)")
        
        // Use static method to filter and sort windows, passing the app and history mode
        self.options = WindowChooserView.sortWindows(windows, app: app, isHistory: isHistory)
        Logger.debug("WindowChooserView init - After filtering count: \(self.options.count)")
        
        self.callback = callback
        self.targetApp = app
        self.dockAnchor = dockAnchor
        
        
        
        // Calculate height based on filtered options count
        let validWindowCount = self.options.count
        let calculatedHeight = Constants.UI.windowHeight(for: validWindowCount)
        //Logger.debug("Height calculation details:")
        //Logger.debug("  - Valid window count: \(validWindowCount)")
        //Logger.debug("  - Calculated height: \(calculatedHeight)")
        
        super.init(frame: NSRect(
            x: 0, 
            y: 0, 
            width: Constants.UI.windowWidth, 
            height: calculatedHeight
        ))

        // Find the topmost window from sorted list
        if let frontmost = self.options.first(where: { window in
            var frontValue: AnyObject?
            if AXUIElementCopyAttributeValue(window.window, "AXMain" as CFString, &frontValue) == .success,
               let isFront = frontValue as? Bool {
                return isFront
            }
            return false
        }) {
            Logger.debug("Topmost window: \(frontmost.name)")
            self.topmostWindow = frontmost.window
            //self.topmostWindow = self.options[0].window
            //self.updateTopmostWindow(frontmost.window)
        }
        
        // Set title based on mode immediately
        setupTitle(isHistory ? "Recent Windows" : appName)
        setupButtons()
        
        
        // Create thumbnail view only for non-history mode
        if !isHistory {
            self.thumbnailView = WindowThumbnailView(
                targetApp: app,
                dockAnchor: dockAnchor,
                options: self.options,
                windowChooser: self.window?.windowController as? WindowChooserController
            )
            // Keep previews idle until the pointer actually hovers a row.
            thumbnailView?.hideThumbnail()
        }
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    private func setupTitle(_ appName: String) {
        let iconSize: CGFloat = 18
        headerIcon.image = targetApp.icon
        headerIcon.frame = NSRect(x: rowFrame(at: 0).minX + 16, y: Constants.UI.menuInset + (Constants.UI.headerHeight - iconSize) / 2,
                                  width: iconSize, height: iconSize)
        addSubview(headerIcon)

        titleField = NSTextField(labelWithString: "")
        titleField.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
        titleField.lineBreakMode = .byTruncatingTail
        addSubview(titleField)
        updateTitle(appName)
    }

    private func updateTitle(_ title: String) {
        titleField.stringValue = title
        // The list of recent windows belongs to no single app.
        headerIcon.isHidden = isHistoryMode
        let x = isHistoryMode ? Constants.UI.menuInset + 10 : Constants.UI.menuTitleX
        let height = titleField.intrinsicContentSize.height
        titleField.frame = NSRect(x: x, y: Constants.UI.menuInset + (Constants.UI.headerHeight - height) / 2,
                                  width: bounds.width - x - Constants.UI.menuInset - 10, height: height)
    }

    private func rowFrame(at index: Int) -> NSRect {
        NSRect(x: Constants.UI.menuInset, y: Constants.UI.menuInset + Constants.UI.headerHeight + CGFloat(index) * Constants.UI.rowHeight,
               width: Constants.UI.windowWidth - Constants.UI.menuInset * 2, height: Constants.UI.rowHeight)
    }

    /// Slot of the window controls at the start of a row.
    private func controlFrame(at index: Int, slot: Int) -> NSRect {
        let row = rowFrame(at: index)
        return NSRect(x: row.minX + 5 + CGFloat(slot) * 20, y: row.minY, width: 20, height: row.height)
    }
    
    private func setupButtons() {
        clearHoverEffect()

        clearButtonsForRefresh()
        
        rowIcons.forEach { $0.removeFromSuperview() }
        rowIcons.removeAll()
        
        for (index, windowInfo) in options.enumerated() {
            /*Logger.debug("Creating button for window:")
            Logger.debug("  - Index: \(index)")
            Logger.debug("  - Name: \(windowInfo.name)")
            Logger.debug("  - ID: \(windowInfo.cgWindowID ?? 0)")*/
            
            let button = createButton(for: windowInfo, at: index)
            let closeButton = createCloseButton(for: windowInfo, at: index)
            
            addSubview(button)
            addSubview(closeButton)
            buttons.append(button)
            closeButtons.append(closeButton)
            
            // Add app icon only in history mode
            if isHistoryMode {
                addAppIcon(for: windowInfo, at: index, button: button)
            }
            
            // Only add minimize button in normal mode, but always add window control buttons for regular windows
            if !windowInfo.isAppElement {  // Remove the cgWindowID check
                // Add minimize button only in normal mode
                if !isHistoryMode {
                    let hideButton = createHideButton(for: windowInfo, at: index)
                    addSubview(hideButton)
                    hideButtons.append(hideButton)
                    
                }
                
                // Always create window control buttons for actual windows
                for (position, action) in [#selector(moveWindowLeft(_:)), #selector(maximizeWindow(_:)), #selector(moveWindowRight(_:))].enumerated() {
                    let sideButton = createSideButton(for: windowInfo, at: index, position: position, action: action)
                    addSubview(sideButton)
                    sideButtons.append(sideButton)
                }
            }
        }
    }

    private func clearButtonsForRefresh() {
        buttons.forEach { button in
            button.trackingAreas.forEach { button.removeTrackingArea($0) }
            button.target = nil
            button.action = nil
            button.layer?.removeAllAnimations()
            button.layer?.removeFromSuperlayer()
            button.removeFromSuperview()
        }

        hideButtons.forEach { button in
            button.trackingAreas.forEach { button.removeTrackingArea($0) }
            button.target = nil
            button.action = nil
            button.layer?.removeAllAnimations()
            button.layer?.removeFromSuperlayer()
            button.removeFromSuperview()
        }

        closeButtons.forEach { button in
            button.trackingAreas.forEach { button.removeTrackingArea($0) }
            button.target = nil
            button.action = nil
            button.layer?.removeAllAnimations()
            button.layer?.removeFromSuperlayer()
            button.removeFromSuperview()
        }

        sideButtons.forEach { button in
            button.trackingAreas.forEach { button.removeTrackingArea($0) }
            button.target = nil
            button.action = nil
            button.layer?.removeAllAnimations()
            button.layer?.removeFromSuperlayer()
            button.removeFromSuperview()
        }

        buttons.removeAll(keepingCapacity: false)
        hideButtons.removeAll(keepingCapacity: false)
        closeButtons.removeAll(keepingCapacity: false)
        sideButtons.removeAll(keepingCapacity: false)
    }
    
    // Add helper function to check if it's a CGWindow entry
    private func isCGWindowEntry(_ windowInfo: WindowInfo) -> Bool {
        return windowInfo.cgWindowID != nil && windowInfo.isAppElement
    }
    
    private func addAppIcon(for windowInfo: WindowInfo, at index: Int, button: NSButton) {
        let iconSize: CGFloat = 16
        let slot = controlFrame(at: index, slot: 1)
        let iconImageView = NSImageView(frame: NSRect(x: slot.midX - iconSize / 2, y: slot.midY - iconSize / 2,
                                                      width: iconSize, height: iconSize))
        
        // Try to get app icon from running app
        if let cgWindowID = windowInfo.cgWindowID,
           let windowList = CGWindowListCopyWindowInfo([.optionIncludingWindow], cgWindowID) as? [[CFString: Any]],
           let cgWindowInfo = windowList.first,
           let ownerPID = cgWindowInfo[kCGWindowOwnerPID] as? pid_t,
           let runningApp = NSRunningApplication(processIdentifier: ownerPID) {
            iconImageView.image = runningApp.icon
        } else {
            // Fallback for AX windows
            var pid: pid_t = 0
            if AXUIElementGetPid(windowInfo.window, &pid) == .success,
               let runningApp = NSRunningApplication(processIdentifier: pid) {
                iconImageView.image = runningApp.icon
            }
        }
        
        // Configure icon view
        iconImageView.imageScaling = .scaleProportionallyDown
        
        addSubview(iconImageView)
        rowIcons.append(iconImageView)
    }
    
    private func createButton(for windowInfo: WindowInfo, at index: Int) -> WindowRowButton {
        let button = WindowRowButton(frame: rowFrame(at: index))
        button.tag = index
        button.target = self
        button.action = #selector(buttonClicked(_:))
        button.title = windowInfo.name
        button.alignment = .left
        button.isBordered = false
        button.setButtonType(.momentaryChange)
        button.lineBreakMode = .byTruncatingTail
        button.titleInsets = titleInsets(isHovered: false, isAppElement: windowInfo.isAppElement)
        minimizedStateByTag[index] = isMinimized(windowInfo.window)
        applyStoredTextState(to: button)
        return button
    }

    /// Titles use the room of the side buttons while those are hidden.
    private func titleInsets(isHovered: Bool, isAppElement: Bool) -> (left: CGFloat, right: CGFloat) {
        let showsSideButtons = isHovered && !isAppElement
        // Labels pad their text by 2 points, buttons do not.
        return (Constants.UI.menuTitleX - Constants.UI.menuInset + 2, showsSideButtons ? Constants.UI.sideButtonWidth * 3 + 10 : 10)
    }

    private func isMinimized(_ window: AXUIElement) -> Bool {
        var value: AnyObject?
        return AXUIElementCopyAttributeValue(window, kAXMinimizedAttribute as CFString, &value) == .success && value as? Bool == true
    }

    private func createHideButton(for windowInfo: WindowInfo, at index: Int) -> WindowControlButton {
        WindowControlButton(kind: isMinimized(windowInfo.window) ? .restore : .minimize, frame: controlFrame(at: index, slot: 1),
                            tag: index, target: self, action: #selector(hideButtonClicked(_:)))
    }

    private func setHoveredRow(_ tag: Int?) {
        for button in closeButtons + hideButtons { button.isRowHovered = button.tag == tag }
        for button in sideButtons { button.isHidden = button.tag != tag }
        for button in buttons {
            button.titleInsets = titleInsets(isHovered: button.tag == tag, isAppElement: options[safe: button.tag]?.isAppElement ?? false)
        }
    }
    
    private func updateHoverBackground(for button: NSButton) {
        if hoveredButtonTag != button.tag {
            hoveredButtonTag = button.tag
            setHoveredRow(button.tag)
        }
        let backgroundView: NSView
        if let existingView = hoverBackgroundView {
            backgroundView = existingView
        } else {
            let newView = NSView(frame: .zero)
            newView.wantsLayer = true
            newView.layer?.cornerRadius = 7
            newView.layer?.masksToBounds = true
            hoverBackgroundView = newView
            backgroundView = newView
        }

        // Wrap every layer mutation in a transaction with implicit animations
        // disabled. Without this, CALayer applies its default 0.25 s implicit
        // animation to backgroundColor / position changes, which makes the
        // highlight visibly chase the cursor instead of snapping. The cost of
        // the begin/commit pair is far below a single CGColor allocation.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        if backgroundView.isHidden {
            backgroundView.isHidden = false
        }

        backgroundView.layer?.backgroundColor = (effectiveAppearance.isDarkMode
            ? NSColor(white: 1, alpha: 0.14)
            : NSColor(white: 0, alpha: 0.09)).cgColor

        let newFrame = button.frame.insetBy(dx: 0, dy: 1)
        if backgroundView.frame != newFrame {
            backgroundView.frame = newFrame
        }

        // The hover background sits BELOW every button — we don't actually
        // need to re-position it relative to a specific button. Adding it
        // once at the bottom of the subview stack (and leaving it there)
        // turns the per-hover work into a pure frame mutation, instead of a
        // subview-list re-walk + relayout on every move. Big win on long
        // chooser sessions because addSubview also invalidates parent layout.
        if backgroundView.superview !== self {
            if let firstSubview = self.subviews.first, firstSubview !== backgroundView {
                self.addSubview(backgroundView, positioned: .below, relativeTo: firstSubview)
            } else {
                self.addSubview(backgroundView)
            }
            lastHoverRelativeButton = button
        }
    }

    private func applyHoverEffect(for button: NSButton) {
        updateHoverBackground(for: button)
        applyStoredTextState(to: button)
    }

    private func clearHoverEffect() {
        Logger.perf("hover", "clear hover tag=\(hoveredButtonTag.map(String.init) ?? "nil")")
        pendingThumbnailHoverWorkItem?.cancel()
        pendingThumbnailHoverWorkItem = nil
        thumbnailView?.cancelPendingThumbnailWork()
        // Hide instead of tear-down: removeFromSuperview + nil forces us to
        // rebuild the layer on the next hover. Hiding lets us reuse the same
        // CALayer (with its allocated backing store) and just snap it back
        // into view on the next button hover. Wrapped in a no-action
        // transaction so toggling isHidden doesn't trigger a fade animation.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        hoverBackgroundView?.isHidden = true
        CATransaction.commit()
        hoveredButtonTag = nil
        lastScheduledThumbnailTag = nil
        setHoveredRow(nil)
    }

    private func scheduleThumbnailHover(for buttonTag: Int) {
        guard !WindowThumbnailView.arePreviewsDisabled() else { return }
        guard lastScheduledThumbnailTag != buttonTag else { return }
        guard buttonTag < options.count else { return }

        let windowInfo = options[buttonTag]
        guard !windowInfo.isAppElement else { return }

        pendingThumbnailHoverWorkItem?.cancel()
        lastScheduledThumbnailTag = buttonTag
        let sequence = hoverSequenceNumber

        if isHistoryMode {
            Logger.perf("hover", "schedule thumbnail seq=\(sequence) tag=\(buttonTag) delay=0ms history=true")
        } else {
            if thumbnailView == nil {
                thumbnailView = WindowThumbnailView(
                    targetApp: targetApp,
                    dockAnchor: dockAnchor,
                    options: [windowInfo],
                    windowChooser: self.window?.windowController as? WindowChooserController
                )
            } else {
                thumbnailView?.updateOptions([windowInfo])
            }

            if thumbnailView?.hasUsableCachedThumbnail(for: windowInfo) == true {
                // Even on a cache hit, showing the thumbnail repositions an
                // NSPanel and can call orderFront/makeKey, all of which run on
                // the main thread. If we do that in the same tick as the
                // highlight, the highlight repaint is delayed until after the
                // panel work completes. Defer to the next runloop tick so the
                // hover background paints first and the menu feels instant.
                Logger.perf("hover", "schedule thumbnail seq=\(sequence) tag=\(buttonTag) delay=0ms cached=true async=true")
                let work = DispatchWorkItem { [weak self] in
                    guard let self = self,
                          self.hoveredButtonTag == buttonTag,
                          buttonTag < self.options.count else { return }
                    let info = self.options[buttonTag]
                    self.thumbnailView?.showThumbnail(for: info, withTimer: false)
                }
                pendingThumbnailHoverWorkItem = work
                DispatchQueue.main.async(execute: work)
                return
            }
            Logger.perf("hover", "schedule thumbnail seq=\(sequence) tag=\(buttonTag) delay=0ms cached=false")
        }

        let workItem = DispatchWorkItem { [weak self] in
            guard let self = self,
                  self.hoveredButtonTag == buttonTag,
                  buttonTag < self.options.count else { return }

            Logger.perf("hover", "fire thumbnail seq=\(sequence) tag=\(buttonTag)")
            let windowInfo = self.options[buttonTag]

            Logger.debug("""
                Showing thumbnail for window:
                - Name: \(windowInfo.name)
                - CGWindowID: \(windowInfo.cgWindowID ?? 0)
                - Is App Element: \(windowInfo.isAppElement)
                """)

            if self.isHistoryMode {
                self.prepareHistoryThumbnail(windowInfo: windowInfo)
            } else {
                if self.thumbnailView == nil {
                    self.thumbnailView = WindowThumbnailView(
                        targetApp: self.targetApp,
                        dockAnchor: self.dockAnchor,
                        options: [windowInfo],
                        windowChooser: self.window?.windowController as? WindowChooserController
                    )
                } else {
                    self.thumbnailView?.updateOptions([windowInfo])
                }

                self.thumbnailView?.showThumbnail(for: windowInfo, withTimer: false, skipDebounce: true)
            }
        }

        // No debounce: schedule on the next runloop tick so the hover
        // highlight gets a chance to paint first, but don't burn the 12 ms
        // delay. If the user keeps moving, the next scheduleThumbnailHover()
        // cancels this work item before it fires.
        pendingThumbnailHoverWorkItem = workItem
        DispatchQueue.main.async(execute: workItem)
    }

    private func prepareHistoryThumbnail(windowInfo: WindowInfo) {
        if let cgWindowID = windowInfo.cgWindowID,
           let windowList = CGWindowListCopyWindowInfo([.optionIncludingWindow], cgWindowID) as? [[CFString: Any]],
           let cgWindowInfo = windowList.first,
           let ownerPID = cgWindowInfo[kCGWindowOwnerPID] as? pid_t,
           let runningApp = NSRunningApplication(processIdentifier: ownerPID) {
            let updatedWindowInfo = WindowInfo(
                window: windowInfo.window,
                name: windowInfo.name,
                cgWindowID: cgWindowID,
                isAppElement: windowInfo.isAppElement
            )

            if thumbnailView == nil {
                thumbnailView = WindowThumbnailView(
                    targetApp: runningApp,
                    dockAnchor: dockAnchor,
                    options: [updatedWindowInfo],
                    windowChooser: self.window?.windowController as? WindowChooserController
                )
            } else {
                thumbnailView?.updateTargetApp(runningApp)
                thumbnailView?.updateOptions([updatedWindowInfo])
            }

            thumbnailView?.showThumbnail(for: updatedWindowInfo, withTimer: false)
            return
        }

        var pid: pid_t = 0
        if AXUIElementGetPid(windowInfo.window, &pid) == .success,
           let runningApp = NSRunningApplication(processIdentifier: pid) {
            if thumbnailView == nil {
                thumbnailView = WindowThumbnailView(
                    targetApp: runningApp,
                    dockAnchor: dockAnchor,
                    options: [windowInfo],
                    windowChooser: self.window?.windowController as? WindowChooserController
                )
            } else {
                thumbnailView?.updateTargetApp(runningApp)
                thumbnailView?.updateOptions([windowInfo])
            }

            thumbnailView?.showThumbnail(for: windowInfo, withTimer: false)
        }
    }
    
    @objc private func buttonClicked(_ sender: NSButton) {
        Logger.debug("Button clicked - tag: \(sender.tag)")
        
        thumbnailView?.hideThumbnail(removePanel: true)
        
        let windowInfo = options[sender.tag]
        Logger.debug("Selected window info - Name: \(windowInfo.name), ID: \(windowInfo.cgWindowID ?? 0)")
        
        let windowController = self.window?.windowController as? WindowChooserController
        
        if isHistoryMode {
            if let cgWindowID = windowInfo.cgWindowID,
               let windowList = CGWindowListCopyWindowInfo([.optionIncludingWindow], cgWindowID) as? [[CFString: Any]],
               let cgWindowInfo = windowList.first,
               let ownerPID = cgWindowInfo[kCGWindowOwnerPID] as? pid_t,
               let app = NSRunningApplication(processIdentifier: ownerPID) {
                
                let windows = AccessibilityService.shared.listApplicationWindows(for: app)
                if !windows.isEmpty { topmostWindow = windows[0].window }
                
                if let matchingWindow = windows.first(where: { $0.cgWindowID == cgWindowID }) ?? 
                                      windows.first(where: { $0.name == windowInfo.name }) {
                    AccessibilityService.shared.focusWindow(matchingWindow.window, for: app)
                } else {
                    AccessibilityService.shared.focusWindow(windowInfo.window, for: app)
                }
                
                windowController?.close()
                return
            }
        }
        
        var pid: pid_t = 0
        if windowInfo.cgWindowID != nil && AXUIElementGetPid(windowInfo.window, &pid) != .success {
            callback?(windowInfo.window, false)
            windowController?.close()
            return
        }
        
        if windowInfo.isAppElement {
            handleAppElementClick()
            return
        }
        
        // Focus the selected window and close immediately
        AccessibilityService.shared.focusWindow(windowInfo.window, for: targetApp)
        
        var minimizedValue: AnyObject?
        let isMinimized = AXUIElementCopyAttributeValue(windowInfo.window, kAXMinimizedAttribute as CFString, &minimizedValue) == .success &&
                         (minimizedValue as? Bool == true)
        if isMinimized {
            AXUIElementSetAttributeValue(windowInfo.window, kAXMinimizedAttribute as CFString, false as CFTypeRef)
        }
        
        windowController?.close()
    }
    
    private func handleAppElementClick() {
        // print("Processing click for app: \(targetApp.localizedName ?? "Unknown")")
        
        let hasVisibleWindows = hasVisibleWindows(for: targetApp)
        
        if targetApp.isActive && hasVisibleWindows {
            // print("App is active with visible windows, hiding")
            AccessibilityService.shared.hideAllWindows(for: targetApp)
            targetApp.hide()
            closeWindowChooser()
        } else {
            // print("App needs activation")
            // Keep window chooser alive during app launch
            let currentWindowChooser = self.window?.windowController as? WindowChooserController
            
            launchApp()
            
            // Wait for app to fully launch and windows to appear
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                guard let self = self else { return }
                
                // Check if windows appeared
                let updatedWindows = AccessibilityService.shared.listApplicationWindows(for: self.targetApp)
                if !updatedWindows.isEmpty {
                    self.updateWindows(updatedWindows)
                    currentWindowChooser?.refreshMenu()
                } else {
                    // If no windows appeared after timeout, close the chooser
                    self.closeWindowChooser()
                }
            }
        }
    }
    
    private func hasVisibleWindows(for app: NSRunningApplication) -> Bool {
        // Use .optionAll to get all windows including minimized ones
        let windowList = CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[CFString: Any]] ?? []
        
        return windowList.contains { info in
            guard let pid = info[kCGWindowOwnerPID] as? pid_t,
                  pid == app.processIdentifier,
                  let layer = info[kCGWindowLayer] as? Int32,
                  layer == kCGNormalWindowLevel else {
                return false
            }
            
            return true
        }
    }
    
    private func launchApp() {
        // First try regular activation
        targetApp.activate(options: [.activateIgnoringOtherApps])
        
        // If the app is already running but needs window restoration
        if targetApp.isFinishedLaunching {
            Logger.debug("App is already running, trying to restore windows")
            // Give the app a moment to respond to activation
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                guard let self = self else { return }
                
                // If still no visible windows, try launching again
                if !self.hasVisibleWindows(for: self.targetApp) {
                    Logger.debug("No visible windows after activation, trying relaunch")
                    if let bundleURL = self.targetApp.bundleURL {
                        let configuration = NSWorkspace.OpenConfiguration()
                        configuration.activates = true
                        
                        NSWorkspace.shared.openApplication(
                            at: bundleURL,
                            configuration: configuration,
                            completionHandler: nil
                        )
                    }
                }
            }
        } else {
            // App isn't running, do a fresh launch
            if let bundleURL = targetApp.bundleURL {
                let configuration = NSWorkspace.OpenConfiguration()
                configuration.activates = true
                
                NSWorkspace.shared.openApplication(
                    at: bundleURL,
                    configuration: configuration,
                    completionHandler: nil
                )
            }
        }
    }
    
    private func closeWindowChooser() {
        NotificationCenter.default.post(name: NSNotification.Name("WindowChooserDidClose"), object: nil)
        if let windowController = self.window?.windowController as? WindowChooserController {
            windowController.close()
        }
    }
    
    @objc private func hideButtonClicked(_ sender: NSButton) {
        let windowInfo = options[sender.tag]
        let windowController = self.window?.windowController as? WindowChooserController

        // Check current minimized state
        var minimizedValue: AnyObject?
        let isMinimized = AXUIElementCopyAttributeValue(windowInfo.window, kAXMinimizedAttribute as CFString, &minimizedValue) == .success &&
                          (minimizedValue as? Bool == true)
        
        if isMinimized {
            // Unminimize and raise the window
            AXUIElementSetAttributeValue(windowInfo.window, kAXMinimizedAttribute as CFString, false as CFTypeRef)
            AccessibilityService.shared.raiseWindow(windowInfo: windowInfo, for: targetApp)
            
            // Update topmost window
            topmostWindow = windowInfo.window
        } else {
            // Minimize the window
            AccessibilityService.shared.minimizeWindow(windowInfo: windowInfo, for: targetApp)
            
            // If this was the topmost window, clear it
            if windowInfo.window == topmostWindow {
                topmostWindow = nil
            }
        }

        // Update menu with new window states
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            guard let self = self else { return }
            let updatedWindows = AccessibilityService.shared.listApplicationWindows(for: self.targetApp)
            windowController?.updateWindows(updatedWindows, for: self.targetApp, at: self.dockAnchor)
        }
    }

    
    deinit {
        print("WindowChooserView deinit")
        // Remove the thumbnail cleanup logic
        // thumbnailView?.hideThumbnail()
        
        // Capture values before async operation
        let thumbnailViewToClean = thumbnailView
        let buttonsToClean = buttons
        let hideButtonsToClean = hideButtons
        let closeButtonsToClean = closeButtons

        //Task { @MainActor in
            //DispatchQueue.main.asyncAfter(deadline: .now() + 10) { // Add a delay of 0.1 seconds
                //thumbnailViewToClean?.hideThumbnail()
            //}
        //}
        
        // Force close all thumbnails
        /*Task { @MainActor in
            WindowThumbnailView.forceCloseAllThumbnails()
            
            // Clean up thumbnail view
            await thumbnailViewToClean?.cleanup()
            
            // Clean up tracking areas
            let allButtons = buttonsToClean + hideButtonsToClean + closeButtonsToClean
            for button in allButtons {
                for area in button.trackingAreas {
                    button.removeTrackingArea(area)
                }
            }
        }*/
        
        // Clear reference
        thumbnailView = nil
    }

    /// Snap left, maximize and snap right at the end of a row.
    private func createSideButton(for windowInfo: WindowInfo, at index: Int, position: Int, action: Selector) -> NSButton {
        let row = rowFrame(at: index)
        let width = Constants.UI.sideButtonWidth
        let button = NSButton(frame: NSRect(x: row.maxX - 6 - CGFloat(3 - position) * width, y: row.minY,
                                            width: width, height: row.height))
        button.isBordered = false
        button.imagePosition = .imageOnly
        button.tag = index
        button.target = self
        button.action = action
        button.isHidden = true
        updateSideButton(button, for: windowInfo.window)
        return button
    }

    private func updateSideButton(_ button: NSButton, for window: AXUIElement) {
        let (symbol, label, isActive) = switch button.action {
        case #selector(moveWindowLeft(_:)):
            ("rectangle.lefthalf.filled", "Linke Bildschirmhälfte", isWindowInPosition(window, onLeft: true))
        case #selector(moveWindowRight(_:)):
            ("rectangle.righthalf.filled", "Rechte Bildschirmhälfte", isWindowInPosition(window, onLeft: false))
        default:
            (isWindowOnSecondaryDisplay(window) ? "2.square.fill" : "rectangle.fill", "Bildschirm füllen", isWindowMaximized(window))
        }
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)?
            .withSymbolConfiguration(.init(pointSize: 13, weight: .regular))
        button.setAccessibilityLabel(label)
        button.contentTintColor = isActive ? .controlAccentColor : .secondaryLabelColor
    }
    
    // Add method to check if window is maximized
    private func isWindowMaximized(_ window: AXUIElement) -> Bool {
        guard let screen = NSScreen.main else { return false }
        
        var positionValue: AnyObject?
        var sizeValue: AnyObject?
        var position = CGPoint.zero
        var size = CGSize.zero
        
        if AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &positionValue) == .success,
           let cfPosition = positionValue,
           CFGetTypeID(cfPosition) == AXValueGetTypeID(),
           AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &sizeValue) == .success,
           let cfSize = sizeValue,
           CFGetTypeID(cfSize) == AXValueGetTypeID() {
            let posRef = cfPosition as! AXValue
            let sizeRef = cfSize as! AXValue
            AXValueGetValue(posRef, .cgPoint, &position)
            AXValueGetValue(sizeRef, .cgSize, &size)
            
            let visibleFrame = screen.visibleFrame
            
            // Calculate window coverage percentage
            let windowArea = size.width * size.height
            let screenArea = visibleFrame.width * visibleFrame.height
            let coveragePercentage = (windowArea / screenArea) * 100
            
            // Consider window maximized if it covers more than 80% of screen space
            return coveragePercentage > 80
        }
        return false
    }
    
    // Add maximize window action
    @objc private func maximizeWindow(_ sender: NSButton) {
        let currentTime = ProcessInfo.processInfo.systemUptime
        let isDoubleClick = (currentTime - lastMaximizeClickTime) < doubleClickInterval
        lastMaximizeClickTime = currentTime
        
        let window = options[sender.tag].window
        
        if isDoubleClick && NSScreen.screens.count > 1 {
            // Double-click behavior - move to secondary display
            positionWindow(window, maximize: true, useSecondaryDisplay: true)
            
            // Add refresh after a small delay to ensure window has moved
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                guard let self = self else { return }
                
                self.refreshButtons(for: window, at: sender.tag)
                
                // Also refresh the entire menu to update all states
                if let windowController = self.window?.windowController as? WindowChooserController {
                    windowController.refreshMenu()
                }
            }
        } else {
            // Single click behavior
            if isWindowMaximized(window) {
                centerWindow(window)
            } else {
                positionWindow(window, maximize: true, useSecondaryDisplay: false)
            }
        }
    }
    
    // Update positionWindow to handle maximization
    private func positionWindow(_ window: AXUIElement, onLeft: Bool? = nil, maximize: Bool = false, useSecondaryDisplay: Bool = false) {
        // Get the appropriate screen
        let screen: NSScreen
        if useSecondaryDisplay {
            guard let secondaryScreen = NSScreen.screens.first(where: { $0 != NSScreen.main }) else {
                return
            }
            screen = secondaryScreen
        } else {
            guard let mainScreen = NSScreen.main else { return }
            screen = mainScreen
        }
        
        // First unminimize and unhide to ensure proper sizing
        AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, false as CFTypeRef)
        AXUIElementSetAttributeValue(window, kAXHiddenAttribute as CFString, false as CFTypeRef)
        
        // Ensure window is active and raised first
        AXUIElementPerformAction(window, kAXRaiseAction as CFString)
        targetApp.activate(options: [.activateIgnoringOtherApps])
        
        // Small delay to ensure window is ready
        usleep(5000)
        
        // Get the target screen's frame
        let visibleFrame = screen.visibleFrame
        
        var newSize: CGSize
        var position: CGPoint
        
        if maximize {
            // Use the screen's full dimensions
            newSize = CGSize(
                width: visibleFrame.width,
                height: visibleFrame.height
            )
            position = CGPoint(
                x: visibleFrame.minX,
                y: screen == NSScreen.main ? 0 : visibleFrame.minY  // Set Y to 0 for primary screen only
            )
        } else {
            let margin = Constants.UI.screenEdgeMargin
            let usableWidth = (visibleFrame.width - (margin * 3)) / 2
            newSize = CGSize(width: usableWidth, height: visibleFrame.height)
            position = CGPoint(
                x: onLeft! ? visibleFrame.minX + margin : visibleFrame.maxX - usableWidth - margin,
                y: 0
            )
        }
        
        // Set size and position in a single batch with proper error handling
        if let sizeValue = AXValueCreate(.cgSize, &newSize),
           let positionValue = AXValueCreate(.cgPoint, &position) {
            
            // Set position first
            let posResult = AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, positionValue)
            usleep(1000)
            
            // Then set size
            let sizeResult = AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sizeValue)
            usleep(1000)
            
            // Log results for debugging
            Logger.debug("Position set result: \(posResult == .success ? "success" : "failed")")
            Logger.debug("Size set result: \(sizeResult == .success ? "success" : "failed")")
            
            // Force window refresh to ensure it's frontmost
            usleep(5000)
            var refreshPos = CGPoint(x: position.x + 1, y: position.y)
            if let refreshValue = AXValueCreate(.cgPoint, &refreshPos) {
                AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, refreshValue)
                usleep(1000)
                
                if let originalValue = AXValueCreate(.cgPoint, &position) {
                    AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, originalValue)
                }
            }
            
            // Update all buttons after positioning
            if let index = options.firstIndex(where: { $0.window == window }) {
                refreshButtons(for: window, at: index)
            }
        }
    }
    
    // Add new method to refresh all buttons
    private func refreshButtons(for window: AXUIElement, at index: Int) {
        let minimized = isMinimized(window)
        minimizedStateByTag[index] = minimized
        hideButtons.first { $0.tag == index }?.kind = minimized ? .restore : .minimize
        sideButtons.filter { $0.tag == index }.forEach { updateSideButton($0, for: window) }
        buttons.first { $0.tag == index }.map(applyStoredTextState)
    }
    
    // Add helper method to WindowChooserView to check window position
    private func isWindowInPosition(_ window: AXUIElement, onLeft: Bool) -> Bool {
        guard let screen = NSScreen.main else { return false }
        
        var positionValue: AnyObject?
        var sizeValue: AnyObject?
        var position = CGPoint.zero
        var size = CGSize.zero
        
        if AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &positionValue) == .success,
           let cfPosition = positionValue,
           CFGetTypeID(cfPosition) == AXValueGetTypeID(),
           AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &sizeValue) == .success,
           let cfSize = sizeValue,
           CFGetTypeID(cfSize) == AXValueGetTypeID() {
            let posRef = cfPosition as! AXValue
            let sizeRef = cfSize as! AXValue
            AXValueGetValue(posRef, .cgPoint, &position)
            AXValueGetValue(sizeRef, .cgSize, &size)
            
            let visibleFrame = screen.visibleFrame
            let margin = Constants.UI.screenEdgeMargin
            let expectedWidth = (visibleFrame.width - (margin * 3)) / 2
            
            // Calculate expected positions
            let leftPosition = visibleFrame.minX + margin
            let rightPosition = visibleFrame.maxX - expectedWidth - margin
            
            // Increase tolerance for position and size checks
            let tolerance: CGFloat = 10.0  // Increased from 5.0
            let widthTolerance: CGFloat = 20.0  // Separate tolerance for width
            
            let isExpectedWidth = abs(size.width - expectedWidth) < widthTolerance
            
            if onLeft {
                return abs(position.x - leftPosition) < tolerance && isExpectedWidth
            } else {
                return abs(position.x - rightPosition) < tolerance && isExpectedWidth
            }
        }
        return false
    }
    
    @objc private func moveWindowLeft(_ sender: NSButton) {
        let window = options[sender.tag].window
        positionWindow(window, onLeft: true)
        // Add small delay to ensure window has moved
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            self?.refreshButtons(for: window, at: sender.tag)
        }
    }
    
    @objc private func moveWindowRight(_ sender: NSButton) {
        let window = options[sender.tag].window
        positionWindow(window, onLeft: false)
        // Add small delay to ensure window has moved
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            self?.refreshButtons(for: window, at: sender.tag)
        }
    }
    
    // Add method to check if window is on secondary display
    private func isWindowOnSecondaryDisplay(_ window: AXUIElement) -> Bool {
        guard NSScreen.screens.count > 1,
              let mainScreen = NSScreen.main,
              let windowFrame = getWindowFrame(window) else {
            return false
        }
        
        let windowCenter = CGPoint(
            x: windowFrame.midX,
            y: windowFrame.midY
        )
        
        // Check if window center is on any non-main screen
        return NSScreen.screens
            .filter { $0 != mainScreen }
            .contains { screen in
                screen.frame.contains(windowCenter)
            }
    }
    
    // Add helper to get window frame
    private func getWindowFrame(_ window: AXUIElement) -> CGRect? {
        var positionValue: AnyObject?
        var sizeValue: AnyObject?
        var position = CGPoint.zero
        var size = CGSize.zero
        
        guard AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &positionValue) == .success,
              let cfPosition = positionValue,
              CFGetTypeID(cfPosition) == AXValueGetTypeID(),
              AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &sizeValue) == .success,
              let cfSize = sizeValue,
              CFGetTypeID(cfSize) == AXValueGetTypeID() else {
            return nil
        }
        
        let posRef = cfPosition as! AXValue
        let sizeRef = cfSize as! AXValue
        AXValueGetValue(posRef, .cgPoint, &position)
        AXValueGetValue(sizeRef, .cgSize, &size)
        
        return CGRect(origin: position, size: size)
    }
    
    // Add method to update button image and color
    // Add new method to center window
    private func centerWindow(_ window: AXUIElement) {
        guard let screen = NSScreen.main else { return }
        
        let visibleFrame = screen.visibleFrame
        
        // Calculate window size as 70% of screen size
        let width = visibleFrame.width * 0.7
        let height = visibleFrame.height * 0.7
        
        // Calculate center position
        let centerX = visibleFrame.minX + (visibleFrame.width - width) / 2
        let centerY = visibleFrame.minY + (visibleFrame.height - height) / 2
        
        // Set window size
        var size = CGSize(width: width, height: height)
        if let sizeValue = AXValueCreate(.cgSize, &size) {
            AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sizeValue)
        }
        
        // Set window position
        var position = CGPoint(x: centerX, y: centerY)
        if let positionValue = AXValueCreate(.cgPoint, &position) {
            AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, positionValue)
        }
        
        // Update other buttons
        if let index = options.firstIndex(where: { $0.window == window }) {
            refreshButtons(for: window, at: index)
        }
    }
    
    // Add new method to handle close button clicks
    @objc private func closeButtonClicked(_ sender: NSButton) {
        let windowInfo = options[sender.tag]
        
        // Store window controller reference before any operations
        let windowController = self.window?.windowController as? WindowChooserController
        
        if windowInfo.isAppElement {
            // For app elements (entire application), just terminate and close
            targetApp.terminate()
            windowController?.close()
            
        } else {
            // Add pid declaration here
            var pid: pid_t = 0
            if windowInfo.cgWindowID != nil && AXUIElementGetPid(windowInfo.window, &pid) != .success {
                // For CGWindow entries, use CGWindow-based closing
                AccessibilityService.shared.closeWindow(windowInfo: windowInfo, for: targetApp)
                
                // Close window chooser after a delay
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                    guard let self = self else { return }
                    windowController?.close()
                    
                    // Reopen window chooser after another short delay
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                        if let (_, _, dockAnchor) = DockService.shared.findAppUnderMouse() {
                            let updatedWindows = AccessibilityService.shared.listApplicationWindows(for: self.targetApp)
                            if !updatedWindows.isEmpty {
                                windowController?.updateWindows(updatedWindows, for: self.targetApp, at: dockAnchor)
                                windowController?.window?.makeKeyAndOrderFront(nil)
                            }
                        }
                    }
                }
                
            } else {
                // For regular AX windows
                let window = windowInfo.window
                
                var closeButtonRef: CFTypeRef?
                if AXUIElementCopyAttributeValue(window, kAXCloseButtonAttribute as CFString, &closeButtonRef) == .success,
                   CFGetTypeID(closeButtonRef!) == AXUIElementGetTypeID() {
                    let closeButton = closeButtonRef as! AXUIElement
                    AXUIElementPerformAction(closeButton, kAXPressAction as CFString)
                    
                    // Close window chooser after a delay
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                        guard let self = self else { return }
                        windowController?.close()
                        
                        // Reopen window chooser after another short delay
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                            if let (_, _, dockAnchor) = DockService.shared.findAppUnderMouse() {
                                let updatedWindows = AccessibilityService.shared.listApplicationWindows(for: self.targetApp)
                                if !updatedWindows.isEmpty {
                                    windowController?.updateWindows(updatedWindows, for: self.targetApp, at: dockAnchor)
                                    windowController?.window?.makeKeyAndOrderFront(nil)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
    
    // Move createCloseButton back inside WindowChooserView
    private func createCloseButton(for windowInfo: WindowInfo, at index: Int) -> WindowControlButton {
        let button = WindowControlButton(kind: .close, frame: controlFrame(at: index, slot: 0),
                                         tag: index, target: self, action: #selector(closeButtonClicked(_:)))
        if windowInfo.isAppElement { button.setAccessibilityLabel("App beenden") }
        return button
    }

    private func hasSameWindowOrdering(as windows: [WindowInfo]) -> Bool {
        guard options.count == windows.count else { return false }

        for (current, updated) in zip(options, windows) {
            if current.cgWindowID != updated.cgWindowID {
                return false
            }

            if current.name != updated.name || current.isAppElement != updated.isAppElement {
                return false
            }
        }

        return true
    }
    
    func updateWindows(_ windows: [WindowInfo], forceNormalMode: Bool = false) {
        // Reset history mode if needed
        if forceNormalMode {
            self.isHistoryMode = false
            
            // Also update title immediately
            updateTitle(targetApp.localizedName ?? "Unknown")
        }
        
        // Use static method to filter and sort
        let sortedWindows = WindowChooserView.sortWindows(windows, app: targetApp, isHistory: isHistoryMode)
        let windowsChanged = !hasSameWindowOrdering(as: sortedWindows)
        self.options = sortedWindows
        
        // Find the topmost window from sorted list
        if let frontmost = self.options.first(where: { window in
            var frontValue: AnyObject?
            if AXUIElementCopyAttributeValue(window.window, "AXMain" as CFString, &frontValue) == .success,
               let isFront = frontValue as? Bool {
                return isFront
            }
            return false
        }) {
            self.topmostWindow = frontmost.window
        }
        
        // Update frame height based on filtered windows count
        let newHeight = Constants.UI.windowHeight(for: self.options.count)
        if let windowController = self.window?.windowController as? WindowChooserController {
            windowController.updateWindowSize(to: newHeight)
        }
        
        if windowsChanged {
            // Recreate all buttons only when the actual window list changed.
            setupButtons()
        } else {
            updateButtonStates()
        }
        
        // Force layout update
        needsLayout = true
        window?.contentView?.needsLayout = true
        
        // Update thumbnail view options instead of recreating
        if !isHistoryMode {
            if thumbnailView == nil {
                thumbnailView = WindowThumbnailView(
                    targetApp: targetApp,
                    dockAnchor: dockAnchor,
                    options: self.options,
                    windowChooser: self.window?.windowController as? WindowChooserController
                )
            } else {
                // Just update the options for existing thumbnailView
                thumbnailView?.updateOptions(self.options)
            }
        }
    }

    func cleanup() {
        clearHoverEffect()
        thumbnailView?.hideThumbnail(removePanel: true)
        thumbnailView?.cleanup()
        thumbnailView = nil
        
        // Remove tracking areas and clear event monitors
        buttons.forEach { button in
            button.trackingAreas.forEach { button.removeTrackingArea($0) }
            button.target = nil
            button.action = nil
        }
        hideButtons.forEach { button in
            button.trackingAreas.forEach { button.removeTrackingArea($0) }
            button.target = nil
            button.action = nil
        }
        closeButtons.forEach { button in
            button.trackingAreas.forEach { button.removeTrackingArea($0) }
            button.target = nil
            button.action = nil
        }
        sideButtons.forEach { button in
            button.trackingAreas.forEach { button.removeTrackingArea($0) }
            button.target = nil
            button.action = nil
        }
        
        // Remove buttons from view hierarchy and clear their layers
        buttons.forEach { button in
            button.layer?.removeFromSuperlayer()
            button.removeFromSuperview()
        }
        hideButtons.forEach { button in
            button.layer?.removeFromSuperlayer()
            button.removeFromSuperview()
        }
        closeButtons.forEach { button in
            button.layer?.removeFromSuperlayer()
            button.removeFromSuperview()
        }
        sideButtons.forEach { button in
            button.layer?.removeFromSuperlayer()
            button.removeFromSuperview()
        }
        
        // Clear title field
        titleField?.stringValue = ""
        titleField?.removeFromSuperview()
        titleField = nil
        
        // Clear arrays
        buttons.removeAll(keepingCapacity: false)
        hideButtons.removeAll(keepingCapacity: false)
        closeButtons.removeAll(keepingCapacity: false)
        sideButtons.removeAll(keepingCapacity: false)
        options.removeAll(keepingCapacity: false)
        minimizedStateByTag.removeAll(keepingCapacity: false)
        
        // Clear other references
        callback = nil
        topmostWindow = nil
        
        // Remove self from superview
        self.removeFromSuperview()
        
        
    }

    // Add new method to update button states
    private func updateButtonStates() {
        for (index, windowInfo) in options.enumerated() {
            refreshButtons(for: windowInfo.window, at: index)
        }
    }

    private func updateHoverForCurrentMouseLocation() {
        guard let window else { return }

        let locationInView = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        guard bounds.contains(locationInView) else {
            if hoveredButtonTag != nil {
                clearHoverEffect()
            }
            return
        }

        if let hoveredButton = buttons.first(where: { $0.frame.contains(locationInView) }) {
            if hoveredButtonTag != hoveredButton.tag {
                hoverSequenceNumber &+= 1
                let sequence = hoverSequenceNumber
                Logger.perf("hover", "move seq=\(sequence) from=\(hoveredButtonTag.map(String.init) ?? "nil") to=\(hoveredButton.tag)")
                thumbnailView?.cancelPendingThumbnailWork()
                applyHoverEffect(for: hoveredButton)
                Logger.perf("hover", "highlight applied seq=\(sequence) tag=\(hoveredButton.tag)")
                scheduleThumbnailHover(for: hoveredButton.tag)
            }
        } else if hoveredButtonTag != nil {
            clearHoverEffect()
        }
    }

    func syncHoverToCurrentMouseLocation() {
        updateHoverForCurrentMouseLocation()
    }

    private func applyStoredTextState(to button: NSButton) {
        let isMain = !isHistoryMode && options[safe: button.tag]?.window == topmostWindow
        button.font = .systemFont(ofSize: NSFont.systemFontSize, weight: isMain ? .medium : .regular)
        button.contentTintColor = minimizedStateByTag[button.tag] == true ? .secondaryLabelColor : .labelColor
    }

    func configureForMode(_ mode: WindowChooserMode) {
        switch mode {
        case .normal:
            titleField.stringValue = "Choose Window"
            // Ensure we reset to showing minimize/maximize buttons
            iconImageView?.isHidden = true
            minimizeButton?.isHidden = false
            maximizeButton?.isHidden = false
            
        case .history:
            titleField.stringValue = "Recent Windows"
            // Show icon instead of minimize/maximize buttons
            iconImageView?.isHidden = false
            minimizeButton?.isHidden = true
            maximizeButton?.isHidden = true
        }
        
        // Force layout update
        self.needsLayout = true
    }

    // When window becomes key, make this view first responder
    /*override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.makeFirstResponder(self)
        
        // Ensure view is layer-backed
        self.wantsLayer = true
        self.layer?.backgroundColor = NSColor.clear.cgColor
        
        // Update thumbnail view's window chooser reference
        if let controller = window?.windowController as? WindowChooserController {
            Task { @MainActor in
                thumbnailView?.updateWindowChooser(controller)
                Logger.debug("Updated thumbnail view's window chooser from viewDidMoveToWindow")
            }
        }
    }*/

    func selectNextItem() {
        // print("🔍 selectNextItem called")
        // print("  - Current index: \(selectedIndex)")
        // print("  - Options count: \(options.count)")
        // print("  - Buttons count: \(buttons.count)")
        
        // Guard against empty options
        guard !options.isEmpty else {
            // print("  - ⚠️ No options available")
            return
        }
        
        selectedIndex = (selectedIndex + 1) % options.count
        // print("  - New index: \(selectedIndex)")
        updateSelection()
    }
    
    func selectPreviousItem() {
        // print("🔍 selectPreviousItem called")
        // print("  - Current index: \(selectedIndex)")
        // print("  - Options count: \(options.count)")
        // print("  - Buttons count: \(buttons.count)")
        
        // Guard against empty options
        guard !options.isEmpty else {
            // print("  - ⚠️ No options available")
            return
        }
        
        selectedIndex = (selectedIndex - 1 + options.count) % options.count
        // print("  - New index: \(selectedIndex)")
        updateSelection()
    }
    
    func selectCurrentItem() {
        guard selectedIndex >= 0 && selectedIndex < options.count else { return }
        
        let windowInfo = options[selectedIndex]
        
        thumbnailView?.hideThumbnail(removePanel: true)
        
        var pid: pid_t = 0
        if AXUIElementGetPid(windowInfo.window, &pid) == .success,
           let selectedApp = NSRunningApplication(processIdentifier: pid) {
            var minimizedValue: AnyObject?
            let isMinimized = AXUIElementCopyAttributeValue(windowInfo.window, kAXMinimizedAttribute as CFString, &minimizedValue) == .success &&
                             (minimizedValue as? Bool == true)
            
            if isMinimized {
                AXUIElementSetAttributeValue(windowInfo.window, kAXMinimizedAttribute as CFString, false as CFTypeRef)
            }
            
            AccessibilityService.shared.focusWindow(windowInfo.window, for: selectedApp)
        } else {
            callback?(windowInfo.window, false)
        }
        
        if let windowController = self.window?.windowController as? WindowChooserController {
            windowController.close()
        }
    }
    
    private func updateSelection() {
        // Guard against empty options
        guard !options.isEmpty else { return }
        
        if let selectedButton = buttons.first(where: { $0.tag == selectedIndex }) {
            let windowInfo = options[selectedIndex]
            
            // In history mode, we need to find the correct app for each window
            if isHistoryMode {
                if let cgWindowID = windowInfo.cgWindowID,
                   let windowList = CGWindowListCopyWindowInfo([.optionIncludingWindow], cgWindowID) as? [[CFString: Any]],
                   let cgWindowInfo = windowList.first,
                   let ownerPID = cgWindowInfo[kCGWindowOwnerPID] as? pid_t,
                   let runningApp = NSRunningApplication(processIdentifier: ownerPID) {
                    
                    // Create a proper WindowInfo object from the CGWindow info
                    let updatedWindowInfo = WindowInfo(
                        window: windowInfo.window,
                        name: windowInfo.name,
                        cgWindowID: cgWindowID,
                        isAppElement: windowInfo.isAppElement
                    )
                    
                    // Create thumbnail view with the correct app and window info
                    if thumbnailView == nil {
                        thumbnailView = WindowThumbnailView(
                            targetApp: runningApp,
                            dockAnchor: dockAnchor,
                            options: [updatedWindowInfo],
                            windowChooser: self.window?.windowController as? WindowChooserController
                        )
                    } else {
                        thumbnailView?.updateTargetApp(runningApp)
                        thumbnailView?.updateOptions([updatedWindowInfo])
                    }
                    thumbnailView?.showThumbnail(for: updatedWindowInfo, withTimer: false)
                } else {
                    // Fallback for AX windows
                    var pid: pid_t = 0
                    if AXUIElementGetPid(windowInfo.window, &pid) == .success,
                       let runningApp = NSRunningApplication(processIdentifier: pid) {
                        if thumbnailView == nil {
                            thumbnailView = WindowThumbnailView(
                                targetApp: runningApp,
                                dockAnchor: dockAnchor,
                                options: [windowInfo],
                                windowChooser: self.window?.windowController as? WindowChooserController
                            )
                        } else {
                            thumbnailView?.updateTargetApp(runningApp)
                            thumbnailView?.updateOptions([windowInfo])
                        }
                        thumbnailView?.showThumbnail(for: windowInfo, withTimer: false)
                    }
                    
                }
            } else {
                // Normal mode - use existing thumbnail logic
                if !windowInfo.isAppElement {
                    if thumbnailView == nil {
                        thumbnailView = WindowThumbnailView(
                            targetApp: targetApp,
                            dockAnchor: dockAnchor,
                            options: [windowInfo],
                            windowChooser: self.window?.windowController as? WindowChooserController
                        )
                    } else {
                        thumbnailView?.updateOptions([windowInfo])
                    }
                    thumbnailView?.showThumbnail(for: windowInfo, withTimer: false)
                }
            }
            
            applyHoverEffect(for: selectedButton)
        }
    }

    func updateWindowHeight() {
        let newHeight = Constants.UI.windowHeight(for: self.options.count)
        if let windowController = self.window?.windowController as? WindowChooserController {
            windowController.updateWindowSize(to: newHeight)
        }
    }
}

// Add WindowChooserMode enum if it doesn't exist
enum WindowChooserMode {
    case normal
    case history
}
