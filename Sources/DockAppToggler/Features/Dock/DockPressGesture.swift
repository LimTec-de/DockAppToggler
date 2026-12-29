import CoreGraphics

/// Decides who handles a left press on a running app's Dock icon. Plain clicks are
/// ours; modifier clicks, drags and long presses belong to the Dock.
struct DockPressGesture {
    enum Release {
        case click, ownedByDock, elsewhere
    }

    private enum Phase {
        case idle, withheld(origin: CGPoint), ownedByDock
    }

    static let longPressDelay: Duration = .milliseconds(500)
    private static let dragThreshold: CGFloat = 5
    private static let dockModifiers: CGEventFlags = [.maskCommand, .maskControl, .maskAlternate, .maskShift]

    private var phase = Phase.idle
    /// Identifies the current press, so a late long-press timer cannot act on a newer one.
    private(set) var pressID = 0

    /// Returns true when the press must be withheld from the Dock.
    mutating func begin(at point: CGPoint, isOnAppIcon: Bool, modifiers: CGEventFlags) -> Bool {
        pressID += 1
        guard isOnAppIcon else {
            phase = .idle
            return false
        }
        guard modifiers.isDisjoint(with: Self.dockModifiers) else {
            phase = .ownedByDock
            return false
        }
        phase = .withheld(origin: point)
        return true
    }

    /// Returns true when the withheld press became a drag and must be handed to the Dock.
    mutating func drag(to point: CGPoint) -> Bool {
        guard case .withheld(let origin) = phase,
              hypot(point.x - origin.x, point.y - origin.y) > Self.dragThreshold else { return false }
        phase = .ownedByDock
        return true
    }

    /// Returns true when the withheld press became a long press and must be handed to the Dock.
    mutating func hold(pressID: Int) -> Bool {
        guard pressID == self.pressID, case .withheld = phase else { return false }
        phase = .ownedByDock
        return true
    }

    mutating func end() -> Release {
        defer { phase = .idle }
        switch phase {
        case .idle: return .elsewhere
        case .withheld: return .click
        case .ownedByDock: return .ownedByDock
        }
    }
}
