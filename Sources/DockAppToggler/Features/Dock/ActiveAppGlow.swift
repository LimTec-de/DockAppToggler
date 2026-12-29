import AppKit
import ApplicationServices

/// Puts a glowing white ring around the Dock icon of the frontmost app.
@MainActor
final class ActiveAppGlow {
    private static let restingInterval: TimeInterval = 0.25
    private static let trackingInterval: TimeInterval = 1.0 / 60
    /// Keeps following a Dock that slides out after the pointer left it.
    private static let trackingDuration: TimeInterval = 1

    private let panel: NSPanel
    private let glowView = GlowView()
    private var app: NSRunningApplication?
    private var dockItem: AXUIElement?
    private var itemFrame: NSRect?
    private var trackUntil: TimeInterval = 0
    private var timer: Timer?

    init() {
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        panel.level = NSWindow.Level(Int(CGWindowLevelForKey(.dockWindow)) + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        // Clicks and Dock hit tests must reach the icon below.
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.contentView = glowView

        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.update() }
        }
        update()
    }

    /// The Dock does not announce when its icons move, so their position is polled:
    /// slowly at rest, per frame while the Dock is moving.
    private func update() {
        let frontmost = NSWorkspace.shared.frontmostApplication
        let appChanged = frontmost != app
        if appChanged {
            app = frontmost
            dockItem = nil
        }
        // Apps without a Dock icon have nothing to highlight.
        let newFrame = app?.activationPolicy == .regular ? currentItemFrame() : nil

        let now = ProcessInfo.processInfo.systemUptime
        if newFrame != itemFrame || DockService.shared.movesUnderPointer {
            trackUntil = now + Self.trackingDuration
        }
        if newFrame != itemFrame {
            itemFrame = newFrame
            show(newFrame)
        }
        if appChanged { glowView.bloom() }

        let interval = now < trackUntil ? Self.trackingInterval : Self.restingInterval
        timer?.invalidate()
        let timer = Timer(timeInterval: interval, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.update() }
        }
        timer.tolerance = interval / 5
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func currentItemFrame() -> NSRect? {
        if let dockItem, let frame = DockService.shared.frame(of: dockItem) { return frame }
        // Not looked up yet, or the Dock removed the item or restarted.
        dockItem = app.flatMap(DockService.shared.dockItem(for:))
        return dockItem.flatMap(DockService.shared.frame(of:))
    }

    private func show(_ item: NSRect?) {
        // A hidden Dock parks its icons outside the screen.
        guard let item, NSScreen.screens.contains(where: { $0.frame.intersects(item) }) else {
            panel.orderOut(nil)
            return
        }
        let icon = DockGeometry.iconFrame(ofItem: item)
        panel.setFrame(icon.insetBy(dx: -icon.width * GlowView.margin, dy: -icon.width * GlowView.margin), display: true)
        panel.orderFrontRegardless()
    }
}

/// Draws only outside the icon, so the light seems to come from behind it.
private final class GlowView: NSView {
    /// Room for the light on each side, relative to the icon size.
    static let margin: CGFloat = 0.5

    private let glow = CALayer()
    /// The dark shade sets the white light off against a bright Dock.
    private let halos: [(layer: CALayer, color: NSColor, radius: CGFloat)] = [
        (CALayer(), .black, 0.2), (CALayer(), .white, 0.13), (CALayer(), .white, 0.05),
    ]
    private let ring = CAShapeLayer()
    private let cutout = CAShapeLayer()

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        for halo in halos {
            halo.layer.shadowColor = halo.color.cgColor
            halo.layer.shadowOpacity = 1
            halo.layer.shadowOffset = .zero
            glow.addSublayer(halo.layer)
        }
        ring.fillColor = nil
        ring.strokeColor = .white
        glow.addSublayer(ring)
        cutout.fillRule = .evenOdd
        layer?.addSublayer(glow)
        layer?.mask = cutout
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        let iconSize = bounds.width / (1 + 2 * Self.margin)
        let icon = bounds.insetBy(dx: iconSize * Self.margin, dy: iconSize * Self.margin)
        // The gap keeps the ring visible around white icons.
        let gap = max(1, iconSize * 0.03)
        let lineWidth = max(2, iconSize * 0.055)
        func shape(outset: CGFloat) -> CGPath {
            let radius = iconSize * 0.23 + outset
            return CGPath(roundedRect: icon.insetBy(dx: -outset, dy: -outset),
                          cornerWidth: radius, cornerHeight: radius, transform: nil)
        }
        let outside = CGMutablePath(rect: bounds, transform: nil)
        outside.addPath(shape(outset: gap))

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        glow.frame = bounds
        for halo in halos {
            halo.layer.frame = bounds
            halo.layer.shadowPath = shape(outset: gap + lineWidth)
            halo.layer.shadowRadius = iconSize * halo.radius
        }
        ring.frame = bounds
        ring.path = shape(outset: gap + lineWidth / 2)
        ring.lineWidth = lineWidth
        cutout.frame = bounds
        cutout.path = outside
        CATransaction.commit()
    }

    /// The light swells out from behind the icon.
    func bloom() {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.duration = 0.25
        glow.add(fade, forKey: "fade")

        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let swell = CASpringAnimation(keyPath: "transform.scale")
        swell.fromValue = 0.6
        swell.damping = 11
        swell.stiffness = 220
        swell.duration = swell.settlingDuration
        glow.add(swell, forKey: "swell")
    }
}
