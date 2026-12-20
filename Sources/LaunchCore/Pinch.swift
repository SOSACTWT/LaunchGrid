/// Recognizes a single pinch or spread per four-finger contact sequence.
/// Coordinates use trackpad widths on both axes, with timestamps in seconds.
public struct PinchRecognizer {
    public enum Gesture { case pinch, spread }
    public typealias Point = SIMD2<Double>

    private var origin: (center: Point, radius: Double, time: Double)?
    private var lastTime: Double?
    private var fired = false

    public init() {}

    /// A brief loss of the fourth finger should not fire the opposite
    /// gesture. The input source can report just a count for these frames.
    public mutating func interrupt(contactCount: Int) {
        origin = nil
        if contactCount < 3 { fired = false }
    }

    public mutating func update(_ points: [Point], at time: Double) -> Gesture? {
        guard points.count == 4 else {
            interrupt(contactCount: points.count)
            return nil
        }
        // Some drivers stop delivering frames before all fingers have lifted.
        if let lastTime, time - lastTime > 0.2 || time < lastTime {
            self = PinchRecognizer()
        }
        lastTime = time
        guard !fired else { return nil }

        // RMS radius is independent of finger ordering and translation.
        let center = points.reduce(.zero, +) / 4
        let radius = (points.reduce(0) { $0 + squaredLength($1 - center) } / 4).squareRoot()
        guard let origin else {
            self.origin = (center, radius, time)
            return nil
        }

        let change = radius - origin.radius
        guard time - origin.time >= 0.025,
              abs(change) >= max(0.035, origin.radius * 0.2),
              squaredLength(center - origin.center) < 2 * change * change
        else { return nil }
        fired = true
        return change < 0 ? .pinch : .spread
    }

    private func squaredLength(_ v: Point) -> Double { v.x * v.x + v.y * v.y }
}
