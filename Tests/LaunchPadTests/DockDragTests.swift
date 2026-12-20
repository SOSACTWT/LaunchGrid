import AppKit
import XCTest
@testable import LaunchPad

final class DockDragTests: XCTestCase {
    // A second display, left of and below the primary screen, in AppKit screen coordinates.
    private let frame = CGRect(x: -1440, y: -320, width: 1440, height: 900)

    func testBottomDockExcludesMenuBarHomeAndPagingCorners() {
        let visible = CGRect(x: -1440, y: -250, width: 1440, height: 794)
        func accepts(_ x: CGFloat, _ y: CGFloat) -> Bool {
            DockDrag.contains(CGPoint(x: x, y: y), frame: frame, visibleFrame: visible)
        }
        XCTAssertTrue(accepts(-700, -280))
        XCTAssertFalse(accepts(-700, -249))
        XCTAssertFalse(accepts(-700, 565))
        XCTAssertFalse(accepts(-1425, -270))
        XCTAssertFalse(accepts(-12, -270))
        XCTAssertFalse(accepts(-700, -325))
    }

    func testSideDocksLeaveTheVisiblePageEdgesAvailable() {
        for left in [true, false] {
            let visible = CGRect(x: left ? -1380 : -1440, y: -320, width: 1380, height: 864)
            func accepts(_ x: CGFloat, _ y: CGFloat) -> Bool {
                DockDrag.contains(CGPoint(x: x, y: y), frame: frame, visibleFrame: visible)
            }
            let dockX: CGFloat = left ? -1410 : -30
            XCTAssertTrue(accepts(dockX, 100))
            XCTAssertFalse(accepts(left ? -1375 : -65, 100))
            XCTAssertFalse(accepts(left ? -30 : -1410, 100))
            XCTAssertFalse(accepts(dockX, 550))
            XCTAssertFalse(accepts(dockX, -310))
        }
    }

    func testAutoHiddenDockAndMenuBarNeverStartADrag() {
        let visible = CGRect(x: -1439, y: -318, width: 1438, height: 862)
        for point in [CGPoint(x: -1440, y: 0), CGPoint(x: -0.5, y: 0),
                      CGPoint(x: -700, y: -319), CGPoint(x: -700, y: 550)] {
            XCTAssertFalse(DockDrag.contains(point, frame: frame, visibleFrame: visible))
        }
    }

    func testOnlyNonDestructiveExternalOperationsAreOffered() {
        XCTAssertEqual(DockDrag.operations(for: .outsideApplication), [.copy, .link])
        XCTAssertEqual(DockDrag.operations(for: .withinApplication), [])
    }
}
