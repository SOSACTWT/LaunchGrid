import CoreGraphics
import XCTest
@testable import LaunchCore

final class GridTests: XCTestCase {
    func testHitTesting() {
        for width in [800, 1280, 1710, 2560] {
            for style in [Grid.Style.home, .folder] {
                let g = Grid(bounds: CGRect(x: 0, y: 0, width: width, height: width / 2), style: style)
                XCTAssertEqual(g.capacity, Layout.pageSize)
                for i in 0..<g.capacity {
                    let icon = g.icon(i)
                    let center = CGPoint(x: icon.midX, y: icon.midY)
                    XCTAssertTrue(g.cell(i).contains(icon))
                    XCTAssertEqual(g.hit(at: center, count: g.capacity), i)
                    XCTAssertNil(g.hit(at: center, count: i))
                    XCTAssertEqual(g.drop(at: center, count: g.capacity, source: nil, canGroup: true), .group(i))
                }
            }
        }
    }

    func testSequoiaGridAndFolderShareColumnsAndIconSize() {
        let home = Grid(bounds: CGRect(x: 0, y: 0, width: 1440, height: 690), style: .home)
        let folder = Grid(bounds: home.area, style: .folder)
        XCTAssertEqual(home.cell(0).midX, 180, accuracy: 1)
        XCTAssertEqual(home.cell(7).midY - home.cell(0).midY, 138, accuracy: 1)
        XCTAssertEqual(home.iconSize, 89, accuracy: 1)
        XCTAssertEqual(folder.icon(34), home.icon(34))
    }

    func testDrop() {
        let grid = Grid(bounds: CGRect(x: 0, y: 0, width: 1100, height: 660), folder: false)
        let r = grid.icon(5)
        let point = CGPoint(x: r.minX, y: r.midY)
        XCTAssertEqual(grid.drop(at: point, count: 10, source: 1, canGroup: true), .insert(4))
        XCTAssertEqual(grid.drop(at: point, count: 10, source: 6, canGroup: true), .insert(5))
        XCTAssertEqual(grid.drop(at: point, count: 0, source: nil, canGroup: true), .insert(0))
        XCTAssertEqual(grid.drop(at: point, count: 4, source: 1, canGroup: true), .insert(3))
    }

    func testPaging() {
        var motion = PageMotion()
        _ = motion.track(delta: -34, time: 1, began: true)
        _ = motion.track(delta: -42, time: 1.05, began: false)
        XCTAssertEqual(motion.finish(width: 1440, cancelled: false), 1)
        XCTAssertEqual(motion.finish(width: 1440, cancelled: false), 0)
        _ = motion.track(delta: 130, time: 2, began: true)
        XCTAssertEqual(motion.finish(width: 1440, cancelled: true), 0)
        XCTAssertEqual(motion.wheel(delta: 4, time: 3), -1)
        XCTAssertEqual(motion.wheel(delta: 4, time: 3.05), 0)
    }

    func testHoldingFingersStillDoesNotEraseTheDrag() {
        var motion = PageMotion()
        let offset = motion.track(delta: -190, time: 1, began: true)
        XCTAssertEqual(motion.track(delta: 0, time: 1.4, began: false), offset)
        XCTAssertEqual(motion.finish(width: 1512, cancelled: false), 1)
    }

    func testShortFlickAndShortSlowDragHaveDifferentOutcomes() {
        for (dt, expected) in [(0.012, 1), (0.14, 0)] {
            var motion = PageMotion()
            _ = motion.track(delta: -3, time: 1, began: true)
            _ = motion.track(delta: -18, time: 1 + dt, began: false)
            _ = motion.track(delta: -20, time: 1 + 2 * dt, began: false)
            XCTAssertEqual(motion.finish(width: 1512, cancelled: false), expected)
        }
    }

    func testVerticalGestureAndReversalDoNotSwitchPages() {
        var motion = PageMotion()
        XCTAssertEqual(motion.track(delta: 1, vertical: 12, time: 0, began: true), 0)
        XCTAssertEqual(motion.track(delta: 125, vertical: 2, time: 0.03, began: false), 0)
        XCTAssertEqual(motion.finish(width: 1512, cancelled: false), 0)
        _ = motion.track(delta: -184, time: 1, began: true)
        _ = motion.track(delta: 53, time: 1.012, began: false)
        XCTAssertEqual(motion.finish(width: 1512, cancelled: false), 0)
    }

    func testEdgeIsBoundedAndRegrabbingDoesNotJump() {
        let edge = PageMotion.offset(start: 0, travel: 4200, width: 1512, page: 0, count: 4)
        XCTAssertGreaterThan(edge, 0)
        XCTAssertLessThan(edge, 151.2)
        XCTAssertEqual(PageMotion.offset(start: edge, travel: 0, width: 1512, page: 0, count: 4), edge, accuracy: 0.01)
        XCTAssertEqual(PageMotion.offset(start: 0, travel: -4200, width: 1512, page: 3, count: 4), -edge)
        XCTAssertEqual(PageMotion.offset(start: 400, travel: -5, width: 1512, page: 1, count: 4), 395)
        XCTAssertEqual(PageMotion.offset(start: 1800, travel: -5, width: 1512, page: 2, count: 4), 1795)
    }

    func testReleaseCurveStartsAtSwipeVelocityAndAdaptsToDistance() {
        let snap = PageSnap(distance: -1250, width: 1512, velocity: -1300)
        let startSpeed = Double(snap.initialY / PageSnap.initialX) * 1250 / snap.duration
        XCTAssertEqual(startSpeed, 1300, accuracy: 0.01)
        XCTAssertLessThan(PageSnap(distance: -100, width: 1512, velocity: 0).duration, snap.duration)
        XCTAssertLessThan(snap.duration, PageSnap(distance: -1250, width: 1512, velocity: 0).duration)
    }
}
