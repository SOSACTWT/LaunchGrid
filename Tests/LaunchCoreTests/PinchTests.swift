import XCTest
import LaunchCore

final class PinchTests: XCTestCase {
    typealias Point = SIMD2<Double>

    private func hand(_ scale: Double = 1, offset: Point = .zero) -> [Point] {
        let fingers = [Point(-0.12, 0.10), Point(0, 0.15), Point(0.13, 0.10), Point(-0.03, -0.20)]
        return fingers.map { Point(0.5, 0.3) + offset + $0 * scale }
    }

    func testPinchThenSpreadWithRelease() {
        var detector = PinchRecognizer()
        XCTAssertNil(detector.update(hand(), at: 0))
        XCTAssertNil(detector.update(hand(0.94), at: 0.02))
        XCTAssertEqual(detector.update(hand(0.6), at: 0.08), .pinch)
        XCTAssertNil(detector.update(hand(0.5), at: 0.12))
        XCTAssertNil(detector.update(hand(1.1), at: 0.2))
        XCTAssertNil(detector.update([], at: 0.25))
        XCTAssertNil(detector.update(hand(0.5), at: 0.3))
        XCTAssertEqual(detector.update(hand(), at: 0.4), .spread)
    }

    func testSwipeAndSmallMovementsDontTrigger() {
        var detector = PinchRecognizer()
        XCTAssertNil(detector.update(hand(), at: 0))
        XCTAssertNil(detector.update(hand(1.02), at: 0.1))
        XCTAssertNil(detector.update(hand(0.95, offset: Point(0.12, 0.1)), at: 0.15))
        XCTAssertNil(detector.update(hand(0.7, offset: Point(0.23, 0.1)), at: 0.2))
    }

    func testNonFourFingerGesturesAndGapsResetBaseline() {
        var detector = PinchRecognizer()
        XCTAssertNil(detector.update(hand(), at: 0))
        XCTAssertNil(detector.update(Array(hand().prefix(3)), at: 0.04))
        XCTAssertNil(detector.update(hand(0.55), at: 0.09))
        XCTAssertNil(detector.update(hand() + [Point(0.1, 0.2)], at: 0.12))
        XCTAssertNil(detector.update(hand(), at: 0.17))
        XCTAssertNil(detector.update(hand(0.5), at: 1.5))
        XCTAssertEqual(detector.update(hand(0.9), at: 1.6), .spread)
    }

    func testChangingFingerOrderDoesNotMatter() {
        var detector = PinchRecognizer()
        XCTAssertNil(detector.update(hand(), at: 0))
        XCTAssertEqual(detector.update(hand(0.65, offset: Point(-0.012, 0.01)).reversed(), at: 0.08), .pinch)
    }

    func testOneFingerLiftDoesNotRearm() {
        var detector = PinchRecognizer()
        XCTAssertNil(detector.update(hand(), at: 0))
        XCTAssertEqual(detector.update(hand(0.5), at: 0.09), .pinch)
        detector.interrupt(contactCount: 3)
        XCTAssertNil(detector.update(hand(0.5), at: 0.15))
        XCTAssertNil(detector.update(hand(), at: 0.23))
    }
}
