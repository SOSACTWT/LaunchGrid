import AppKit
import LaunchCore
import XCTest
@testable import LaunchPad

final class SwipeContinuityTests: XCTestCase {
    private let pages = (0..<5).map { p in (0..<35).map { "P\(p + 1)-\($0 + 1)" } }

    @MainActor
    func testImmediateSecondGestureHasAdjacentTilesBeforeRelease() throws {
        _ = NSApplication.shared
        guard NSScreen.main != nil else { throw XCTSkip("Requires a display") }
        let board = Board()
        board.frame = CGRect(x: 0, y: 0, width: 900, height: 600)
        let catalog = Catalog()
        let strip = try XCTUnwrap(board.subviews.first)
        for step in [1, -1] {
            let start = step > 0 ? 0 : pages.count - 1
            board.reset(pages: pages, page: start, folders: [:], catalog: catalog)
            board.turn(to: start + step, animated: false)
            // Start the next gesture before the neighbor warm-up gets a run-loop turn.
            board.slide(by: -450 * CGFloat(step))
            let resident = Set(strip.subviews.compactMap { ($0 as? Tile)?.id })
            XCTAssertTrue(Set(pages[start + 2 * step]).isSubset(of: resident), "Missing incoming icons")
            XCTAssertEqual(board.page, start + step)
        }
    }

    @MainActor
    func testBothPagesArePaintedBeforeRelease() throws {
        guard ProcessInfo.processInfo.environment["LAUNCHGRID_MOTION_CHECK"] != nil else {
            throw XCTSkip("Set LAUNCHGRID_MOTION_CHECK=1 for compositor tests")
        }
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main)
        let frame = CGRect(origin: screen.frame.origin, size: CGSize(width: 900, height: 600))
        let panel = LauncherPanel(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        let board = Board()
        panel.contentView = board
        panel.ignoresMouseEvents = true
        panel.alphaValue = 0.01
        board.reset(pages: pages, page: 0, folders: [:], catalog: Catalog())
        panel.orderFront(nil)
        defer { panel.orderOut(nil) }
        // Count visible pixels in each half and in the center column. At half
        // travel the gap between pages must replace that column of icons.
        func sample(_ label: String) throws -> (left: Int, right: Int, center: Int) {
            CATransaction.flush()
            RunLoop.main.run(until: Date().addingTimeInterval(0.08))
            let layer = try XCTUnwrap(board.layer?.presentation())
            let context = try XCTUnwrap(CGContext(data: nil, width: 900, height: 600, bitsPerComponent: 8,
                bytesPerRow: 3600, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.translateBy(x: 0, y: 600)
            context.scaleBy(x: 1, y: -1)
            layer.render(in: context)
            let bytes = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
            var ink = (left: 0, right: 0, center: 0)
            for y in stride(from: 0, to: 600, by: 3) {
                for x in stride(from: 0, to: 900, by: 3) where bytes[(y * 900 + x) * 4 + 3] > 50 {
                    if x < 450 { ink.left += 1 } else { ink.right += 1 }
                    if abs(x - 450) < 30 { ink.center += 1 }
                }
            }
            if let dir = ProcessInfo.processInfo.environment["LAUNCHGRID_SWIPE_PREVIEW"] {
                let bitmap = NSBitmapImageRep(cgImage: try XCTUnwrap(context.makeImage()))
                try bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir).appending(path: label + ".png"))
            }
            return ink
        }
        let baseline = try sample("start")
        board.slide(by: -450)
        let both = try sample("tracking")
        XCTAssertEqual(board.page, 0)
        XCTAssertGreaterThan(baseline.center, 500)
        XCTAssertEqual(both.center, 0)
        XCTAssertGreaterThan(both.left, baseline.left / 2)
        XCTAssertGreaterThan(both.right, baseline.right / 2)
        board.turn(to: 1, animated: true, velocity: -1100)
        let snapping = try sample("release")
        XCTAssertGreaterThan(min(snapping.left, snapping.right), min(baseline.left, baseline.right) / 3)
        board.turn(to: 1, animated: false)
        board.slide(by: 450)
        let reverse = try sample("reverse")
        XCTAssertEqual(reverse.center, 0)
        XCTAssertGreaterThan(min(reverse.left, reverse.right), min(baseline.left, baseline.right) / 2)
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            // Pick up the motion again before the compositor displays the snap's first frame.
            board.turn(to: 0, animated: true)
            board.slide(by: 12)
            XCTAssertEqual(board.visibleOffset, -450 + 12, accuracy: 5)
        }
    }
}
