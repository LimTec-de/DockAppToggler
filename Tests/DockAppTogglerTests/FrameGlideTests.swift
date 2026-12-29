import Foundation
import Testing
@testable import DockAppToggler

struct FrameGlideTests {
    private let start = NSRect(x: 100, y: 40, width: 310, height: 81)
    private let next = NSRect(x: 147, y: 40, width: 310, height: 141)

    @Test func flowsToTheTargetWithoutJumpingOrOvershooting() {
        var glide = FrameGlide(from: start, to: next)
        var x = start.minX
        var steps = 0
        while x != next.minX || steps == 0 {
            let frame = glide.advance(by: 1.0 / 60)
            #expect(frame.minX >= x && frame.minX <= next.minX)
            #expect(frame.minX - x <= 14)
            x = frame.minX
            steps += 1
            guard steps < 60 else { break }
        }
        #expect(steps >= 6 && steps <= 15)
        #expect(glide.advance(by: 1.0 / 60) == next)
    }

    @Test func aBusyMainThreadDoesNotMakeItJump() {
        var glide = FrameGlide(from: start, to: next)
        #expect(glide.advance(by: 0.5).minX < 125)
    }

    @Test func aNewTargetTakesOverOnTheWay() {
        var glide = FrameGlide(from: start, to: next)
        let midway = (0..<3).map { _ in glide.advance(by: 1.0 / 60) }.last!
        glide.redirect(to: start)
        #expect(abs(glide.advance(by: 1.0 / 60).minX - midway.minX) <= 14)
        let end = (0..<30).map { _ in glide.advance(by: 1.0 / 60) }.last
        #expect(end == start)
    }
}
