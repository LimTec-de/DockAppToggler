@preconcurrency import Foundation
@preconcurrency import AppKit
@preconcurrency import Carbon

/// Constants used throughout the DockAppToggler application
enum Constants {

    /// Event tap related constants
    enum EventTap {
        static let eventMask: CGEventMask = (1 << CGEventType.mouseMoved.rawValue) |
                                          (1 << CGEventType.leftMouseDown.rawValue) |
                                          (1 << CGEventType.leftMouseUp.rawValue) |
                                          (1 << CGEventType.leftMouseDragged.rawValue) |
                                          (1 << CGEventType.rightMouseDown.rawValue) |
                                          (1 << CGEventType.rightMouseUp.rawValue)
    }

    /// UI-related constants for layout and dimensions
    enum UI {
        // Window dimensions
        static let windowWidth: CGFloat = 310

        // Window chooser
        static let menuInset: CGFloat = 6
        static let headerHeight: CGFloat = 32
        static let rowHeight: CGFloat = 30
        /// App name and window titles share this left edge.
        static let menuTitleX: CGFloat = 54
        
        // Window positioning constants
        static let sideButtonWidth: CGFloat = 24
        static let screenEdgeMargin: CGFloat = 8.0
        static let windowHeightMargin: CGFloat = 40.0  // Margin for window height
        static let dockHeight: CGFloat = 70.0  // Approximate Dock height
        
        // Add constants for centered window size
        static let centeredWindowWidth: CGFloat = 1024
        static let centeredWindowHeight: CGFloat = 768
        
        // Animation duration
        static let animationDuration: TimeInterval = 0.15
        
        /// Height of a window chooser without its arrow.
        static func windowHeight(for windowCount: Int) -> CGFloat {
            menuInset * 2 + headerHeight + CGFloat(max(windowCount, 1)) * rowHeight
        }
        
        // Constants for bubble arrow
        static let arrowHeight: CGFloat = 7
        static let arrowWidth: CGFloat = 18
        static let menuDismissalMargin: CGFloat = 20.0  // Margin around menu for dismissal
    }
    
    /// Bundle identifiers
    enum Identifiers {
        static let dockBundleID = "com.apple.dock"
    }
    
    /// Accessibility-related constants
    enum Accessibility {
        static let windowIDKey = "_AXWindowID" as CFString
        static let windowsKey = kAXWindowsAttribute as CFString
        static let urlKey = kAXURLAttribute as CFString
        static let raiseKey = kAXRaiseAction as CFString
        static let frameKey = kAXPositionAttribute as CFString
        static let sizeKey = kAXSizeAttribute as CFString
        static let focusedKey = kAXFocusedAttribute as CFString
        static let closeKey = "AXCloseAction" as CFString
        static let closeButtonAttribute = kAXCloseButtonAttribute as CFString
    }
    
    /// Performance-related constants
    enum Performance {
        static let mouseDebounceInterval: TimeInterval = 0.05  // 50ms debounce for mouse events
        static let windowRefreshDelay: TimeInterval = 0.01    // 10ms delay for window refresh
        static let minimumWindowRestoreDelay: TimeInterval = 0.02 // 20ms minimum delay between window operations
        static let maxBatchSize: Int = 5  // Maximum number of windows to process in one batch
    }
} 
