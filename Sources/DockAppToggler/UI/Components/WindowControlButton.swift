import AppKit

/// Close and minimize as on a macOS window: gray at rest, colored while the pointer is on the row.
final class WindowControlButton: NSButton {
    enum Kind {
        case close, minimize, restore, quit, forceQuit

        fileprivate var color: NSColor {
            switch self {
            case .close, .quit, .forceQuit: NSColor(srgbRed: 1, green: 0.37, blue: 0.34, alpha: 1)
            case .minimize: NSColor(srgbRed: 1, green: 0.74, blue: 0.18, alpha: 1)
            case .restore: NSColor(srgbRed: 0.16, green: 0.78, blue: 0.25, alpha: 1)
            }
        }

        var label: String {
            switch self {
            case .close: "Fenster schließen"
            case .minimize: "Fenster minimieren"
            case .restore: "Fenster wiederherstellen"
            case .quit: "App beenden"
            case .forceQuit: "Beenden erzwingen"
            }
        }
    }

    private static let diameter: CGFloat = 12

    var kind: Kind {
        didSet { kindChanged() }
    }

    var isRowHovered = false {
        didSet { needsDisplay = true }
    }

    init(kind: Kind, frame: NSRect, tag: Int, target: AnyObject?, action: Selector) {
        self.kind = kind
        super.init(frame: frame)
        self.tag = tag
        self.target = target
        self.action = action
        title = ""
        isBordered = false
        setButtonType(.momentaryChange)
        kindChanged()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func kindChanged() {
        setAccessibilityLabel(kind.label)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let circle = NSRect(x: (bounds.midX - Self.diameter / 2).rounded(), y: (bounds.midY - Self.diameter / 2).rounded(),
                            width: Self.diameter, height: Self.diameter)
        let color = isRowHovered ? kind.color : NSColor.labelColor.withAlphaComponent(0.2)
        (isHighlighted ? color.blended(withFraction: 0.25, of: .black) ?? color : color).setFill()
        NSBezierPath(ovalIn: circle).fill()
        guard isRowHovered else { return }

        let glyph = NSBezierPath()
        func line(_ x1: CGFloat, _ y1: CGFloat, _ x2: CGFloat, _ y2: CGFloat) {
            glyph.move(to: NSPoint(x: circle.midX + x1, y: circle.midY + y1))
            glyph.line(to: NSPoint(x: circle.midX + x2, y: circle.midY + y2))
        }
        switch kind {
        case .close, .quit:
            line(-2.3, -2.3, 2.3, 2.3)
            line(-2.3, 2.3, 2.3, -2.3)
        case .minimize:
            line(-3, 0, 3, 0)
        case .restore:
            line(-3, 0, 3, 0)
            line(0, -3, 0, 3)
        case .forceQuit:
            // Buttons are flipped: the dot is at the bottom.
            line(0, -3.5, 0, 1)
            line(0, 2.5, 0, 3.7)
        }
        glyph.lineWidth = 1.3
        NSColor.black.withAlphaComponent(0.55).setStroke()
        glyph.stroke()
    }
}
