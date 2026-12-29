import AppKit
import Testing
@testable import DockAppToggler

struct DockGeometryTests {
    private let screen = NSRect(x: 0, y: 0, width: 2560, height: 1440)
    private let chooserSize = NSSize(width: 310, height: 70)

    private func geometry(_ edge: DockEdge, magnifiedSize: CGFloat? = nil) -> DockGeometry {
        DockGeometry(edge: edge, tileSize: 45, magnifiedSize: magnifiedSize)
    }

    @Test func chooserSitsAboveABottomDock() {
        let dock = geometry(.bottom)
        let anchor = dock.anchor(forIcon: NSRect(x: 1000, y: 5, width: 47, height: 59), on: screen)
        let frame = dock.chooserFrame(size: chooserSize, anchor: anchor, within: screen)
        #expect(frame == NSRect(x: 868.5, y: 57, width: 310, height: 70))
    }

    @Test func chooserSitsBesideAVerticalDockAndCentersOnTheIcon() {
        let left = geometry(.left)
        let leftIcon = NSRect(x: 5, y: 700, width: 59, height: 47)
        let leftFrame = left.chooserFrame(size: chooserSize, anchor: left.anchor(forIcon: leftIcon, on: screen), within: screen)
        #expect(leftFrame.minX == 64)
        #expect(leftFrame.midY == leftIcon.midY)

        let right = geometry(.right)
        let rightIcon = NSRect(x: 2496, y: 700, width: 59, height: 47)
        let rightFrame = right.chooserFrame(size: chooserSize, anchor: right.anchor(forIcon: rightIcon, on: screen), within: screen)
        #expect(rightFrame.maxX == 2496)
        #expect(rightFrame.midY == rightIcon.midY)
    }

    @Test(arguments: [DockEdge.bottom, .left, .right])
    func chooserStaysOnTheDocksScreenNearItsCorner(edge: DockEdge) {
        let second = NSRect(x: 2560, y: -300, width: 1920, height: 1080)
        let dock = geometry(edge)
        let corner = NSRect(x: edge == .right ? 4420 : 2560, y: -300, width: 59, height: 59)
        let frame = dock.chooserFrame(size: chooserSize, anchor: dock.anchor(forIcon: corner, on: second), within: second)
        #expect(second.contains(frame))
    }

    @Test(arguments: [DockEdge.bottom, .left, .right])
    func anchorDoesNotDependOnHowFarAHiddenDockHasSlidIn(edge: DockEdge) {
        let dock = geometry(edge)
        let size = edge == .bottom ? NSSize(width: 47, height: 59) : NSSize(width: 59, height: 47)
        let shown: NSPoint = switch edge {
        case .bottom: NSPoint(x: 700, y: 5)
        case .left: NSPoint(x: 5, y: 700)
        case .right: NSPoint(x: 2496, y: 700)
        }
        let halfHidden: NSPoint = switch edge {
        case .bottom: NSPoint(x: 700, y: -40)
        case .left: NSPoint(x: -40, y: 700)
        case .right: NSPoint(x: 2541, y: 700)
        }
        #expect(dock.anchor(forIcon: NSRect(origin: shown, size: size), on: screen)
            == dock.anchor(forIcon: NSRect(origin: halfHidden, size: size), on: screen))
    }

    /// Measured on macOS 27: Dock item, height of the icon's top edge and of the tooltip's tip above the screen edge.
    @Test(arguments: [
        (nil, NSSize(width: 47, height: 59), 53, 67),
        (nil, NSSize(width: 66, height: 82), 70, 90),
        (90, NSSize(width: 92, height: 104), 94, 104),
        (128, NSSize(width: 132, height: 148), 131, 147),
        // The same Docks before the icon has grown.
        (90, NSSize(width: 47, height: 59), 94, 104),
        (128, NSSize(width: 60, height: 76), 131, 147),
    ] as [(CGFloat?, NSSize, CGFloat, CGFloat)])
    func chooserCoversTheTooltipButNotTheIcon(magnifiedSize: CGFloat?, item: NSSize, iconTop: CGFloat, tooltipTip: CGFloat) {
        let anchor = geometry(.bottom, magnifiedSize: magnifiedSize)
            .anchor(forIcon: NSRect(origin: NSPoint(x: 700, y: 5), size: item), on: screen)
        // The arrow only covers the middle, so the body has to reach past the tip.
        #expect(anchor.y + Constants.UI.arrowHeight < tooltipTip)
        #expect(anchor.y > iconTop)
    }

    @Test(arguments: [DockEdge.bottom, .left, .right])
    func pointerIsBeyondTheDockOnceItReachesTheChooser(edge: DockEdge) {
        let dock = geometry(edge)
        let (chooser, onChooser, onIcon) = switch edge {
        case .bottom: (NSRect(x: 800, y: 64, width: 310, height: 70), NSPoint(x: 950, y: 64), NSPoint(x: 950, y: 40))
        case .left: (NSRect(x: 64, y: 600, width: 310, height: 70), NSPoint(x: 64, y: 630), NSPoint(x: 40, y: 630))
        case .right: (NSRect(x: 2186, y: 600, width: 310, height: 70), NSPoint(x: 2496, y: 630), NSPoint(x: 2520, y: 630))
        }
        #expect(dock.isBeyondDock(onChooser, chooser: chooser, on: screen))
        #expect(!dock.isBeyondDock(onIcon, chooser: chooser, on: screen))
    }

    @Test(arguments: [DockEdge.bottom, .left, .right])
    func iconsBelowTheChooserStayReachable(edge: DockEdge) {
        let dock = geometry(edge)
        let (icon, artEdge) = switch edge {
        case .bottom: (NSRect(x: 1000, y: 5, width: 47, height: 59), NSPoint(x: 1050, y: 53))
        case .left: (NSRect(x: 5, y: 700, width: 59, height: 47), NSPoint(x: 53, y: 700))
        case .right: (NSRect(x: 2496, y: 700, width: 59, height: 47), NSPoint(x: 2507, y: 700))
        }
        let chooser = dock.chooserFrame(size: chooserSize, anchor: dock.anchor(forIcon: icon, on: screen), within: screen)
        let area = dock.activeArea(ofChooser: chooser)
        #expect(area.contains(chooser))
        #expect(!area.contains(artEdge))
    }

    @Test(arguments: [DockEdge.left, .right])
    func previewDoesNotCoverTheChooserAtAVerticalDock(edge: DockEdge) {
        let dock = geometry(edge)
        let chooser = dock.chooserFrame(size: chooserSize, anchor: NSPoint(x: edge == .left ? 66 : 2494, y: 60), within: screen)
        let preview = dock.previewFrame(size: NSSize(width: 800, height: 560), chooser: chooser, screen: screen, visible: screen)
        #expect(!preview.intersects(chooser))
        #expect(screen.contains(preview))
    }

    @Test func previewClearsTheChooserWhenABottomDockIsHidden() {
        let chooser = NSRect(x: 800, y: 66, width: 310, height: 70)
        // A hidden Dock leaves the whole screen visible.
        let preview = geometry(.bottom).previewFrame(size: NSSize(width: 800, height: 560), chooser: chooser,
                                                     screen: screen, visible: screen)
        #expect(!preview.intersects(chooser))
        #expect(preview.midX == chooser.midX)
    }

    @Test func distanceIsMeasuredFromTheDocksEdge() {
        let second = NSRect(x: 2560, y: -300, width: 1920, height: 1080)
        let point = NSPoint(x: 2570, y: -280)
        #expect(geometry(.bottom).distance(of: point, fromEdgeOf: second) == 20)
        #expect(geometry(.left).distance(of: point, fromEdgeOf: second) == 10)
        #expect(geometry(.right).distance(of: point, fromEdgeOf: second) == 1910)
    }

    @Test(arguments: [NSRect(x: 100, y: 5, width: 47, height: 59), NSRect(x: 5, y: 100, width: 59, height: 47)])
    func iconIsASquareInTheMiddleOfItsItem(item: NSRect) {
        let icon = DockGeometry.iconFrame(ofItem: item)
        #expect(icon.width == icon.height)
        #expect(item.contains(icon))
        #expect(abs(icon.midX - item.midX) < 0.01 && abs(icon.midY - item.midY) < 0.01)
    }
}
