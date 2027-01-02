import AppKit
import ApplicationServices

/// Information about a window, including its accessibility element and metadata
struct WindowInfo: @unchecked Sendable {
    let window: AXUIElement
    let name: String
    let cgWindowID: CGWindowID?
    let isCGWindowOnly: Bool?
    let isAppElement: Bool
    let bundleIdentifier: String?
    var position: CGPoint?
    var size: CGSize?
    var bounds: CGRect?
    /// State when the window was listed; nil if it was not read.
    var isMinimized: Bool?
    var isMain: Bool?
    
    init(window: AXUIElement, 
         name: String, 
         cgWindowID: CGWindowID? = nil,
         isCGWindowOnly: Bool = false,
         isAppElement: Bool = false,
         bundleIdentifier: String? = nil,
         position: CGPoint? = nil,
         size: CGSize? = nil,
         bounds: CGRect? = nil,
         isMinimized: Bool? = nil,
         isMain: Bool? = nil) {
        self.window = window
        self.name = name
        self.cgWindowID = cgWindowID
        self.isCGWindowOnly = isCGWindowOnly
        self.isAppElement = isAppElement
        self.bundleIdentifier = bundleIdentifier
        self.position = position
        self.size = size
        self.bounds = bounds
        self.isMinimized = isMinimized
        self.isMain = isMain
    }

    /// Stands for the app itself, listed when it has no windows.
    static func appEntry(for app: NSRunningApplication, isCGWindowOnly: Bool = false) -> WindowInfo {
        WindowInfo(
            window: AXUIElementCreateApplication(app.processIdentifier),
            name: app.localizedName?.replacingOccurrences(of: "\u{200E}", with: "") ?? "Application",
            isCGWindowOnly: isCGWindowOnly,
            isAppElement: true,
            bundleIdentifier: app.bundleIdentifier
        )
    }
}
