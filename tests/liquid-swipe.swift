// Exercise the same contours used for the pane, its border and the highlight.
import Foundation
import CoreGraphics

@main enum LiquidSwipeTests {
    static func main() {
        precondition(Drop(progress: 0, separation: 0).contour.isEmpty)
        var previous: CGFloat = 0
        for step in 1...100 {
            let drop = Drop(progress: CGFloat(step) / 100, separation: 0)
            let path = drop.contour, bounds = path.boundingBoxOfPath
            precondition(bounds.maxX > previous && bounds.minX >= -0.001)
            precondition(abs(bounds.midY) < 0.001)
            for x in stride(from: 0.1, to: bounds.maxX - 0.01, by: 0.5) {
                precondition(path.contains(CGPoint(x: x, y: 0), using: .evenOdd))
            }
            previous = bounds.maxX
        }
        let ready = Drop(progress: 1, separation: 1)
        precondition(ready.contour.boundingBoxOfPath.minX > 0)
        precondition(ready.contour.contains(CGPoint(x: ready.center, y: 0)))
        precondition(ready.ink == 1)
        precondition(Drop(progress: 2, separation: 1, exit: 1).contour.isEmpty)
        // The first frame after Radian's threshold must already show a gap.
        for progress: CGFloat in [1, 1.1, 1.25] {
            let joined = Drop(progress: progress, separation: 0)
            let split = Drop(progress: progress, separation: 0.01)
            let neck = CGPoint(x: 13, y: 0)
            precondition(joined.contour.contains(neck))
            precondition(!split.contour.contains(neck))
        }
        print("✓ the swipe stays connected until separation and closes on exit")
    }
}
