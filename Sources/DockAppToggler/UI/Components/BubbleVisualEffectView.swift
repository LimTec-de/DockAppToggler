import AppKit

/// Menu background, optionally with an arrow pointing down to the Dock icon.
final class BubbleVisualEffectView: NSVisualEffectView {
    private static let cornerRadius: CGFloat = 12

    var showsArrow = true {
        didSet { updateShape() }
    }

    private let border = CAShapeLayer()
    /// Keeps the Dock's own tooltip from shining through.
    private let tint = CAShapeLayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        material = .menu
        blendingMode = .behindWindow
        state = .active
        wantsLayer = true
        layer?.addSublayer(tint)
        border.fillColor = nil
        border.zPosition = 1
        layer?.addSublayer(border)
        updateShape()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateShape()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateShape() {
        guard bounds.width > 0, bounds.height > 0 else { return }
        // The blur happens in the window server, which only follows the mask image.
        let shape = shape(in: bounds)
        maskImage = NSImage(size: bounds.size, flipped: false) { _ in
            NSColor.black.setFill()
            NSGraphicsContext.current?.cgContext.addPath(shape)
            NSGraphicsContext.current?.cgContext.fillPath()
            return true
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        tint.frame = bounds
        tint.path = shape
        border.frame = bounds
        border.path = self.shape(in: bounds.insetBy(dx: 0.5, dy: 0.5))
        CATransaction.commit()
        updateColors()
        window?.invalidateShadow()
    }

    private func updateColors() {
        let isDark = effectiveAppearance.isDarkMode
        tint.fillColor = NSColor(white: isDark ? 0.16 : 0.96, alpha: 0.88).cgColor
        border.strokeColor = (isDark
            ? NSColor(white: 1, alpha: 0.16)
            : NSColor(white: 1, alpha: 0.5)).cgColor
    }

    private func shape(in rect: NSRect) -> CGPath {
        let arrowHeight = showsArrow ? Constants.UI.arrowHeight : 0
        let body = NSRect(x: rect.minX, y: rect.minY + arrowHeight, width: rect.width, height: rect.height - arrowHeight)
        let bubble = CGPath(roundedRect: body, cornerWidth: Self.cornerRadius, cornerHeight: Self.cornerRadius, transform: nil)
        guard showsArrow else { return bubble }

        let halfWidth = Constants.UI.arrowWidth / 2
        let arrow = CGMutablePath()
        arrow.move(to: CGPoint(x: rect.midX - halfWidth, y: body.minY + 1))
        arrow.addLine(to: CGPoint(x: rect.midX - halfWidth, y: body.minY))
        arrow.addArc(tangent1End: CGPoint(x: rect.midX, y: rect.minY - 1), tangent2End: CGPoint(x: rect.midX + halfWidth, y: body.minY), radius: 2)
        arrow.addLine(to: CGPoint(x: rect.midX + halfWidth, y: body.minY))
        arrow.addLine(to: CGPoint(x: rect.midX + halfWidth, y: body.minY + 1))
        arrow.closeSubpath()
        return bubble.union(arrow)
    }
}
