import AppKit

enum DockEdge: String {
    case bottom, left, right
}

/// Places windows relative to the Dock. All points and frames use AppKit screen
/// coordinates (origin bottom left).
struct DockGeometry {
    let edge: DockEdge
    let tileSize: CGFloat
    /// Largest icon size while the pointer is over the Dock, nil without magnification.
    let magnifiedSize: CGFloat?

    /// Depth of the strip along the screen edge in which Dock icons can be.
    var bandDepth: CGFloat {
        max(Constants.UI.dockHeight, tileSize + 24, (magnifiedSize ?? 0) + 20) + 24
    }

    func distance(of point: NSPoint, fromEdgeOf screen: NSRect) -> CGFloat {
        switch edge {
        case .bottom: point.y - screen.minY
        case .left: point.x - screen.minX
        case .right: screen.maxX - point.x
        }
    }

    /// Point beside the icon where the chooser starts. Its body reaches past the tip of the Dock's own
    /// tooltip, so it covers the tooltips of neighboring icons too. The distance from the screen edge
    /// comes from the icon size, not its position: a hidden Dock may still be sliding in.
    func anchor(forIcon icon: NSRect, on screen: NSRect) -> NSPoint {
        let (iconDepth, iconLength) = edge == .bottom ? (icon.height, icon.width) : (icon.width, icon.height)
        // The icon may still be growing under the pointer. The padding around it does not grow.
        let magnifiedDepth = magnifiedSize.map { $0 * 1.03 + iconDepth - iconLength }
        let bodyDepth = magnifiedDepth.map { max(iconDepth, $0) - 3 } ?? iconDepth + 5
        let depth = edge == .bottom ? bodyDepth - Constants.UI.arrowHeight : bodyDepth
        return switch edge {
        case .bottom: NSPoint(x: icon.midX, y: screen.minY + depth)
        case .left: NSPoint(x: screen.minX + depth, y: icon.midY)
        case .right: NSPoint(x: screen.maxX - depth, y: icon.midY)
        }
    }

    /// Where the pointer keeps the chooser open. No margin toward the Dock, whose icons have their own choosers.
    func activeArea(ofChooser chooser: NSRect) -> NSRect {
        let margin = Constants.UI.menuDismissalMargin
        var area = chooser.insetBy(dx: -margin, dy: -margin)
        switch edge {
        case .bottom:
            area.origin.y += margin
            area.size.height -= margin
        case .left:
            area.origin.x += margin
            area.size.width -= margin
        case .right:
            area.size.width -= margin
        }
        return area
    }

    /// Whether a point is at least as far from the screen edge as the chooser.
    func isBeyondDock(_ point: NSPoint, chooser: NSRect, on screen: NSRect) -> Bool {
        let nearSide = switch edge {
        case .bottom, .left: chooser.origin
        case .right: NSPoint(x: chooser.maxX, y: chooser.minY)
        }
        return distance(of: point, fromEdgeOf: screen) >= distance(of: nearSide, fromEdgeOf: screen)
    }

    /// Point on the Dock's screen edge next to the pointer.
    func edgePoint(near point: NSPoint, on screen: NSRect) -> NSPoint {
        switch edge {
        case .bottom: NSPoint(x: point.x, y: screen.minY)
        case .left: NSPoint(x: screen.minX, y: point.y)
        case .right: NSPoint(x: screen.maxX, y: point.y)
        }
    }

    /// Centers a window along the Dock at `anchor` and keeps it inside `bounds`.
    func chooserFrame(size: NSSize, anchor: NSPoint, within bounds: NSRect) -> NSRect {
        let alongX = Self.clamp(anchor.x - size.width / 2, length: size.width, min: bounds.minX, max: bounds.maxX)
        let alongY = Self.clamp(anchor.y - size.height / 2, length: size.height, min: bounds.minY, max: bounds.maxY)
        let origin = switch edge {
        case .bottom: NSPoint(x: alongX, y: anchor.y)
        case .left: NSPoint(x: anchor.x, y: alongY)
        case .right: NSPoint(x: anchor.x - size.width, y: alongY)
        }
        return NSRect(origin: origin, size: size)
    }

    /// Beside a chooser at a vertical Dock, otherwise centered above the bottom of the screen.
    func previewFrame(size: NSSize, chooser: NSRect, screen: NSRect, visible: NSRect) -> NSRect {
        let gap: CGFloat = 12
        let besideY = Self.clamp(chooser.midY - size.height / 2, length: size.height,
                                 min: visible.minY, max: visible.maxY)
        switch edge {
        case .left where chooser.minX - screen.minX <= bandDepth:
            return NSRect(origin: NSPoint(x: chooser.maxX + gap, y: besideY), size: size)
        case .right where screen.maxX - chooser.maxX <= bandDepth:
            return NSRect(origin: NSPoint(x: chooser.minX - gap - size.width, y: besideY), size: size)
        default:
            let x = Self.clamp(chooser.midX - size.width / 2, length: size.width,
                               min: visible.minX + 20, max: visible.maxX - 20)
            // A hidden Dock leaves the visible frame at the very edge.
            let dockTop = max(visible.minY, screen.minY + Constants.UI.dockHeight)
            return NSRect(origin: NSPoint(x: x, y: dockTop + 100), size: size)
        }
    }

    /// The icon is drawn in the center of its Dock item, which also holds the running indicator.
    static func iconFrame(ofItem item: NSRect) -> NSRect {
        let side = min(item.width, item.height) * 0.79
        return NSRect(x: item.midX - side / 2, y: item.midY - side / 2, width: side, height: side)
    }

    private static func clamp(_ value: CGFloat, length: CGFloat, min lower: CGFloat, max upper: CGFloat) -> CGFloat {
        max(lower, min(value, upper - length))
    }
}
