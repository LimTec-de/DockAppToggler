import AppKit

/// Keeps a hidden Dock out while the pointer is on the window chooser.
///
/// The Dock follows only the mouse events it receives itself. It stays out after a
/// move onto an icon and hides after an exit event, so no Dock setting is touched.
@MainActor
final class DockHold {
    /// Where the pointer last was on a Dock icon, in event coordinates.
    var iconPoint: CGPoint?

    private let dockService = DockService.shared
    private var chooserFrame: (() -> NSRect?)?
    private var timer: Timer?
    private var dockPID: pid_t?
    private var isHolding = false

    func start(chooserFrame: @escaping () -> NSRect?) {
        guard timer == nil, dockService.isDockAutohidden, let dock = dockService.findDockProcess() else { return }
        self.chooserFrame = chooserFrame
        dockPID = dock.processIdentifier
        // Covers the last move before the pointer rests: the Dock may get its exit event after our move.
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.pointerMoved() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// Called for every mouse move, so that the Dock does not visibly start to hide.
    func pointerMoved() {
        guard timer != nil, let iconPoint, let chooser = chooserFrame?(),
              let screen = dockService.getScreenContainingPoint(NSPoint(x: chooser.midX, y: chooser.midY)),
              dockService.geometry.isBeyondDock(NSEvent.mouseLocation, chooser: chooser, on: screen.frame) else { return }
        isHolding = true
        post(CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: iconPoint, mouseButton: .left))
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        chooserFrame = nil
        guard isHolding else { return }
        isHolding = false
        guard !dockService.isPointerOnDock else { return }
        let exit = NSEvent.enterExitEvent(with: .mouseExited, location: .zero, modifierFlags: [],
                                          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: 0,
                                          context: nil, eventNumber: 0, trackingNumber: 0, userData: nil)?.cgEvent
        exit?.location = CGEvent(source: nil)?.location ?? .zero
        post(exit)
    }

    private func post(_ event: CGEvent?) {
        guard let dockPID else { return }
        event?.postToPid(dockPID)
    }
}
