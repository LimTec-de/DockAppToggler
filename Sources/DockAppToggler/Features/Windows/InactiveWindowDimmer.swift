import AppKit

extension Notification.Name {
    static let dimInactiveWindowsStateChanged = Notification.Name("dimInactiveWindowsStateChanged")
}

/// Which area to darken, and where in the window stack.
struct DimmingPlan {
    struct Window: Equatable {
        let number: Int
        /// Belongs to the active app and stays as it is.
        let isActive: Bool
        let frame: NSRect
    }

    enum Position: Equatable {
        case above(Int)
        case below(Int)
    }

    let position: Position
    let area: CGPath

    /// `windows` are ordered front to back. Nil if there is nothing to darken.
    init?(windows: [Window], cornerRadius: CGFloat) {
        guard let first = windows.first, windows.contains(where: { !$0.isActive }) else { return nil }
        let leading = windows.prefix(while: \.isActive)
        position = leading.last.map { .below($0.number) } ?? .above(first.number)

        // Painted back to front, so windows of the active app that lie between
        // others stay bright exactly where they are visible.
        var area: CGPath = CGMutablePath()
        for window in windows.dropFirst(leading.count).reversed() {
            let radius = min(cornerRadius, window.frame.width / 2, window.frame.height / 2)
            let shape = CGPath(roundedRect: window.frame, cornerWidth: radius, cornerHeight: radius, transform: nil)
            area = window.isActive ? area.subtracting(shape) : area.union(shape)
        }
        guard !area.isEmpty else { return nil }
        self.area = area
    }
}

/// Darkens the windows of all apps except the active one.
@MainActor
final class InactiveWindowDimmer {
    static let enabledKey = "DimInactiveWindowsEnabled"

    private static let opacity: Float = 0.18
    private static let restingInterval: TimeInterval = 0.5
    private static let trackingInterval: TimeInterval = 0.1
    /// Windows still move and resize for a moment after switching apps.
    private static let trackingDuration: TimeInterval = 1
    private static let cornerRadius: CGFloat = if #available(macOS 26, *) { 20 } else { 10 }

    private var overlays: [(screen: NSRect, panel: DimmingPanel)] = []
    /// Stays bright while an app without Dock icon, such as Spotlight, is in front of it.
    private var activeApp: NSRunningApplication?
    private var windows: [DimmingPlan.Window] = []
    private var trackUntil: TimeInterval = 0
    private var timer: Timer?

    init() {
        let refresh: @Sendable (Notification) -> Void = { [weak self] _ in
            MainActor.assumeIsolated { self?.update() }
        }
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main, using: refresh)
        }
        NotificationCenter.default.addObserver(forName: .dimInactiveWindowsStateChanged, object: nil, queue: .main, using: refresh)
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.removeOverlays()
                self?.update()
            }
        }
        update()
    }

    private func update() {
        timer?.invalidate()
        timer = nil
        guard UserDefaults.standard.bool(forKey: Self.enabledKey) else {
            removeOverlays()
            return
        }
        if overlays.isEmpty {
            overlays = NSScreen.screens.map { ($0.frame, DimmingPanel(screen: $0.frame, opacity: Self.opacity)) }
        }

        let frontmost = NSWorkspace.shared.frontmostApplication
        let appChanged = frontmost?.activationPolicy == .regular && frontmost != activeApp
        if appChanged { activeApp = frontmost }

        let now = ProcessInfo.processInfo.systemUptime
        let current = currentWindows(frontmost: frontmost)
        if current != windows {
            windows = current
            for overlay in overlays {
                let onScreen = current.filter { $0.frame.intersects(overlay.screen) }
                overlay.panel.show(DimmingPlan(windows: onScreen, cornerRadius: Self.cornerRadius), fading: appChanged)
            }
            trackUntil = now + Self.trackingDuration
        }

        // macOS does not announce changes to the windows of other apps.
        let interval = now < trackUntil ? Self.trackingInterval : Self.restingInterval
        let timer = Timer(timeInterval: interval, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.update() }
        }
        timer.tolerance = interval / 5
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func currentWindows(frontmost: NSRunningApplication?) -> [DimmingPlan.Window] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[CFString: Any]] ?? []
        let overlayNumbers = Set(overlays.map(\.panel.windowNumber))
        let activePIDs = Set([activeApp, frontmost, .current].compactMap { $0?.processIdentifier })
        return list.compactMap { info in
            guard info[kCGWindowLayer] as? Int == 0,
                  info[kCGWindowAlpha] as? Double ?? 0 > 0,
                  let number = info[kCGWindowNumber] as? Int, !overlayNumbers.contains(number),
                  let pid = info[kCGWindowOwnerPID] as? pid_t,
                  let bounds = info[kCGWindowBounds] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds) else { return nil }
            return DimmingPlan.Window(number: number, isActive: activePIDs.contains(pid),
                                      frame: NSScreen.appKitRect(fromEvent: frame))
        }
    }

    private func removeOverlays() {
        overlays.forEach { $0.panel.close() }
        overlays = []
        windows = []
    }
}

private final class DimmingPanel: NSPanel {
    private let shade = CAShapeLayer()

    init(screen: NSRect, opacity: Float) {
        super.init(contentRect: screen, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .normal
        collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none

        shade.fillColor = .black
        shade.opacity = opacity
        shade.frame = NSRect(origin: .zero, size: screen.size)
        let view = NSView()
        view.wantsLayer = true
        view.layer?.addSublayer(shade)
        contentView = view
    }

    func show(_ plan: DimmingPlan?, fading: Bool) {
        guard let plan else {
            orderOut(nil)
            return
        }
        var toPanel = CGAffineTransform(translationX: -frame.minX, y: -frame.minY)
        if fading {
            let fade = CATransition()
            fade.type = .fade
            fade.duration = 0.2
            shade.add(fade, forKey: "fade")
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shade.path = plan.area.copy(using: &toPanel)
        CATransaction.commit()

        switch plan.position {
        case .above(let number): order(.above, relativeTo: number)
        case .below(let number): order(.below, relativeTo: number)
        }
    }
}
