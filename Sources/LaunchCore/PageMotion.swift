import CoreGraphics
import Foundation

/// A phase-delimited touch sequence. A pause erases velocity, never displacement.
public struct PageMotion {
    private enum Axis { case undecided, horizontal, vertical }
    private static let gain: CGFloat = 1.4
    private var axis = Axis.undecided
    private var horizontal: CGFloat = 0
    private var vertical: CGFloat = 0
    private var last: TimeInterval?
    private var lastWheelTurn: TimeInterval = -.infinity
    public private(set) var velocity: CGFloat = 0
    public var isTracking: Bool { axis == .horizontal }
    public init() {}

    public mutating func track(delta: CGFloat, vertical dy: CGFloat = 0,
                               time: TimeInterval, began: Bool) -> CGFloat {
        if began { reset() }
        let elapsed = last.map { time - $0 }
        last = time
        horizontal += delta
        vertical += dy
        if axis == .undecided, max(abs(horizontal), abs(vertical)) >= 3 {
            axis = abs(horizontal) >= abs(vertical) ? .horizontal : .vertical
        }
        guard isTracking else { return 0 }

        // Match direct movement to the travel of a page, smoothing only the
        // velocity estimate. A zero-delta lift is not a sudden stop.
        if let dt = elapsed, dt > 0 {
            if dt > 0.10 { velocity = 0 }
            if delta != 0 {
                let instant = min(9000, max(-9000, Self.gain * delta / max(dt, 0.003)))
                velocity += (instant - velocity) * (1 - exp(-dt / 0.033))
            } else if dt > 0.022 {
                velocity *= exp(-(dt - 0.022) / 0.032)
            }
        }
        return horizontal * Self.gain
    }

    public mutating func finish(width: CGFloat, cancelled: Bool) -> Int {
        defer { reset() }
        guard isTracking, !cancelled, abs(horizontal) > 10 else { return 0 }
        // Use only momentum that still points in the direction of travel.
        // A decisive reversal near lift cancels a partial page turn.
        let dx = horizontal * Self.gain
        let signedSpeed = velocity * (dx < 0 ? -1 : 1)
        let projected = abs(dx) + signedSpeed * 0.13
        guard abs(dx) >= width * 0.52 || projected >= min(130, width * 0.12) else { return 0 }
        return dx < 0 ? 1 : -1
    }

    private mutating func reset() {
        axis = .undecided
        horizontal = 0
        vertical = 0
        last = nil
        velocity = 0
    }

    public mutating func wheel(delta: CGFloat, time: TimeInterval) -> Int {
        guard delta != 0, time - lastWheelTurn > 0.24 else { return 0 }
        lastWheelTurn = time
        return delta < 0 ? 1 : -1
    }

    /// Limit overscroll progressively, including when grabbing a returning edge.
    public static func offset(start: CGFloat, travel: CGFloat, width: CGFloat,
                              page: Int, count: Int) -> CGFloat {
        guard width > 0 else { return 0 }
        let limit = width * 0.095
        func resisted(_ amount: CGFloat) -> CGFloat {
            limit * amount / (limit / 0.36 + amount)
        }
        func unresisted(_ amount: CGFloat) -> CGFloat {
            (limit / 0.36) * amount / max(0.001, limit - amount)
        }
        var base = start
        if page == 0, base > 0 { base = unresisted(base) }
        if page == count - 1, base < 0 { base = -unresisted(-base) }
        let x = base + travel
        if page == 0, x > 0 { return resisted(x) }
        if page == count - 1, x < 0 { return -resisted(-x) }
        // Two quick flicks can leave more than one page of animation in
        // flight. Preserve that starting point when the next swipe grabs it.
        return min(max(width, start), max(min(-width, start), x))
    }
}

/// The first tangent of a cubic timing curve is y1/x1. Scale it to the
/// actual release speed so a small flick doesn't launch a whole page at once.
public struct PageSnap {
    public let duration: TimeInterval
    public let initialY: Float
    public static let initialX: Float = 0.26

    public init(distance: CGFloat, width: CGFloat, velocity: CGFloat) {
        let fraction = min(1, abs(distance) / max(width, 1))
        let speed = max(0, velocity * (distance < 0 ? -1 : 1))
        let base = 0.135 + 0.225 * sqrt(fraction)
        duration = max(0.115, base / (1 + min(speed / 12500, 0.6)))
        initialY = min(0.85, Self.initialX * Float(speed * duration / max(1, abs(distance))))
    }
}
