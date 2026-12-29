import Foundation

/// Finds a window chooser left open after its mouse events were lost.
struct ChooserWatchdog {
    static let timeout: TimeInterval = 30

    private var lastInteraction: TimeInterval = 0

    mutating func noteInteraction(at time: TimeInterval) {
        lastInteraction = time
    }

    /// A pointer resting on the chooser or its Dock icon sends no events but still uses it.
    mutating func shouldClose(at time: TimeInterval, isPointerInside: @autoclosure () -> Bool) -> Bool {
        guard time - lastInteraction > Self.timeout else { return false }
        guard !isPointerInside() else {
            lastInteraction = time
            return false
        }
        return true
    }
}
