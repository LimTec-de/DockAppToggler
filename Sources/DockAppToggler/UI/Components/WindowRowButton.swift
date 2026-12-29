import AppKit

/// Covers a whole row of the window chooser. The title leaves room for the controls on both sides.
final class WindowRowButton: NSButton {
    override class var cellClass: AnyClass? {
        get { Cell.self }
        set {}
    }

    var titleInsets = (left: CGFloat.zero, right: CGFloat.zero) {
        didSet { needsDisplay = true }
    }

    private final class Cell: NSButtonCell {
        override func drawTitle(_ title: NSAttributedString, withFrame frame: NSRect, in controlView: NSView) -> NSRect {
            guard let insets = (controlView as? WindowRowButton)?.titleInsets else {
                return super.drawTitle(title, withFrame: frame, in: controlView)
            }
            let inset = NSRect(x: insets.left, y: frame.minY,
                               width: controlView.bounds.width - insets.left - insets.right, height: frame.height)
            return super.drawTitle(title, withFrame: inset, in: controlView)
        }
    }
}
