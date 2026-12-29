import AppKit

extension NSScreen {
    /// Checks if "Displays have separate spaces" is enabled in Mission Control settings
    static var displaysHaveSeparateSpaces: Bool {
        // This setting is stored in the com.apple.spaces preference domain
        let defaults = UserDefaults(suiteName: "com.apple.spaces")
        return defaults?.bool(forKey: "spans-displays") == false
    }
    
    /// Returns all screens that should have the app visible based on spaces configuration
    static var screensForAppVisibility: [NSScreen] {
        if displaysHaveSeparateSpaces {
            // When displays have separate spaces, we need to be visible on all screens
            return NSScreen.screens
        } else {
            // When displays share spaces, we only need to be on the main screen
            if let mainScreen = NSScreen.main {
                return [mainScreen]
            } else {
                return NSScreen.screens
            }
        }
    }

    /// Converts from event and Accessibility coordinates (origin at the top left of the primary screen).
    static func appKitPoint(fromEvent point: CGPoint) -> NSPoint {
        NSPoint(x: point.x, y: (screens.first?.frame.height ?? 0) - point.y)
    }

    static func appKitRect(fromEvent rect: CGRect) -> NSRect {
        let bottomLeft = appKitPoint(fromEvent: CGPoint(x: rect.minX, y: rect.maxY))
        return NSRect(origin: bottomLeft, size: rect.size)
    }

    static func screen(containing point: NSPoint) -> NSScreen? {
        NSScreen.screens.first { $0.frame.contains(point) }
    }
}
