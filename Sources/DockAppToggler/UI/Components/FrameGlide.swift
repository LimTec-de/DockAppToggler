import Foundation

/// Moves a frame like a critically damped spring: it starts softly, never overshoots, and keeps its
/// momentum when the target changes on the way.
struct FrameGlide {
    /// Higher is faster. At 40 the frame has covered 95 % of the way after 0.12 s.
    private static let stiffness = 40.0
    /// Longer pauses, while the main thread is busy, delay the movement instead of making it jump.
    private static let longestStep: TimeInterval = 1.0 / 30

    private var position: SIMD4<Double>
    private var velocity = SIMD4<Double>.zero
    private(set) var target: NSRect

    init(from start: NSRect, to target: NSRect) {
        position = Self.vector(start)
        self.target = target
    }

    mutating func redirect(to target: NSRect) {
        self.target = target
    }

    /// The frame after `elapsed` seconds; exactly the target once it has arrived.
    mutating func advance(by elapsed: TimeInterval) -> NSRect {
        let time = min(elapsed, Self.longestStep)
        let goal = Self.vector(target)
        let offset = position - goal
        let change = (velocity + Self.stiffness * offset) * time
        let decay = exp(-Self.stiffness * time)
        velocity = (velocity - Self.stiffness * change) * decay
        position = goal + (offset + change) * decay

        let remaining = position - goal
        guard (remaining * remaining).max() > 0.25 else { return target }
        return NSRect(x: position.x.rounded(), y: position.y.rounded(), width: position.z.rounded(), height: position.w.rounded())
    }

    private static func vector(_ frame: NSRect) -> SIMD4<Double> {
        SIMD4(frame.minX, frame.minY, frame.width, frame.height)
    }
}
