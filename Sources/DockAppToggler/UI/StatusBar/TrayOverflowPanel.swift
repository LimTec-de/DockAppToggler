import AppKit
import CoreImage.CIFilterBuiltins

/// App symbols open the corresponding original status menu. A scroll view keeps
/// every entry reachable even on the narrowest built-in display.
@MainActor
final class TrayOverflowPanel: NSObject {
    private var panel: NSPanel?
    private var select: ((String) -> Void)?
    private let imageContext = CIContext()

    var isVisible: Bool { panel?.isVisible == true }

    func show(bundles: [String], on screen: NSScreen, select: @escaping (String) -> Void) throws {
        close()
        self.select = select
        let apps = NSWorkspace.shared.runningApplications
        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.spacing = 2
        stack.edgeInsets = NSEdgeInsets(top: 4, left: 4, bottom: 4, right: 4)
        for bundle in bundles {
            guard let app = apps.first(where: { $0.bundleIdentifier == bundle }), let image = app.icon else {
                throw TrayMenuError.message("Das App-Symbol für \(bundle) konnte nicht geladen werden.")
            }
            let button = NSButton(image: try monochromeIcon(image), target: self, action: #selector(openItem(_:)))
            button.imageScaling = .scaleProportionallyDown
            button.bezelStyle = .recessed
            button.isBordered = false
            button.identifier = NSUserInterfaceItemIdentifier(bundle)
            button.toolTip = app.localizedName ?? bundle
            button.setAccessibilityLabel(app.localizedName ?? bundle)
            button.widthAnchor.constraint(equalToConstant: 24).isActive = true
            button.heightAnchor.constraint(equalToConstant: 24).isActive = true
            stack.addArrangedSubview(button)
        }
        stack.layoutSubtreeIfNeeded()
        let width = min(stack.fittingSize.width, screen.visibleFrame.width - 32)
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: width, height: 32))
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.drawsBackground = false
        stack.frame = NSRect(x: 0, y: 0, width: max(width, stack.fittingSize.width), height: 32)
        scroll.documentView = stack

        let panel = NSPanel(contentRect: scroll.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        let background = NSVisualEffectView(frame: scroll.frame)
        background.material = .popover
        background.blendingMode = .behindWindow
        background.addSubview(scroll)
        panel.contentView = background
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hasShadow = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.contentView?.wantsLayer = true
        panel.contentView?.layer?.cornerRadius = 8
        panel.contentView?.layer?.masksToBounds = true
        panel.setFrameOrigin(NSPoint(
            x: screen.visibleFrame.maxX - width - 8,
            y: screen.frame.maxY - max(screen.safeAreaInsets.top, NSStatusBar.system.thickness) - 36
        ))
        panel.orderFrontRegardless()
        self.panel = panel
    }

    private func monochromeIcon(_ image: NSImage) throws -> NSImage {
        var rect = NSRect(origin: .zero, size: NSSize(width: 18, height: 18))
        guard let source = image.cgImage(forProposedRect: &rect, context: nil, hints: nil) else {
            throw TrayMenuError.message("Das App-Symbol konnte nicht dargestellt werden.")
        }
        let filter = CIFilter.colorControls()
        filter.inputImage = CIImage(cgImage: source)
        filter.saturation = 0
        guard let output = filter.outputImage,
              let result = imageContext.createCGImage(output, from: output.extent) else {
            throw TrayMenuError.message("Das App-Symbol konnte nicht monochrom dargestellt werden.")
        }
        return NSImage(cgImage: result, size: NSSize(width: 18, height: 18))
    }

    @objc private func openItem(_ sender: NSButton) {
        guard let bundle = sender.identifier?.rawValue else { return }
        select?(bundle)
    }

    func close() {
        panel?.orderOut(nil)
        panel = nil
        select = nil
    }
}
