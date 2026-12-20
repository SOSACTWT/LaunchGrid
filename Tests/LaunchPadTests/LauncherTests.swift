import AppKit
import LaunchCore
import XCTest
@testable import LaunchPad

/// Exercise the actual AppKit board in a hidden window. Never open an installed app,
/// change preferences or touch the user's layout.
final class LauncherTests: XCTestCase {
    @MainActor
    func testScrollSequence() throws {
        _ = NSApplication.shared
        guard let screen = NSScreen.main else { throw XCTSkip("Requires a macOS display") }
        let size = CGRect(x: 0, y: 0, width: 900, height: 600)
        let panel = LauncherPanel(contentRect: size, styleMask: .borderless, backing: .buffered, defer: false)
        let library = Library(file: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        let launcher = Launcher(library: library)
        panel.contentView = launcher
        let board = launcher.home
        board.frame = size
        let pages = (0..<4).map { p in (0..<35).map { String(p * 35 + $0) } }
        board.reset(pages: pages, page: 0, folders: [:], catalog: library.catalog)
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let checkAnimation = ProcessInfo.processInfo.environment["LAUNCHGRID_MOTION_CHECK"] != nil && !reduce
        if checkAnimation {
            // Attach to a compositor without taking input or changing the active app.
            panel.ignoresMouseEvents = true
            panel.alphaValue = 0.01
            panel.setFrameOrigin(screen.frame.origin)
            panel.orderFront(nil)
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        }
        defer { panel.orderOut(nil) }
        func scroll(_ x: CGFloat, _ phase: NSEvent.Phase, _ time: Double) {
            launcher.handleScroll(dx: x, dy: 0, phase: phase, precise: true, time: time)
        }
        scroll(0, .mayBegin, 1)
        scroll(-4, .began, 1.01)
        for i in 1...20 {
            scroll(-7, .changed, 1.01 + Double(i) / 120)
            if !reduce {
                XCTAssertEqual(board.visibleOffset, -1.4 * CGFloat(i * 7 + 4), accuracy: 0.1)
            }
        }
        scroll(0, .ended, 1.19)
        XCTAssertEqual(board.page, 1)
        XCTAssertEqual(launcher.lastPage, 1)
        XCTAssertEqual(board.items, pages[1])
        if checkAnimation {
            RunLoop.main.run(until: Date().addingTimeInterval(0.09))
            let moving = board.visibleOffset
            XCTAssertGreaterThan(moving, 0)
            XCTAssertLessThan(moving, size.width - 200)
            scroll(4, .began, 1.28)
            XCTAssertEqual(board.visibleOffset, moving + 5.6, accuracy: 5)
        } else {
            scroll(4, .began, 1.28)
        }
        scroll(100, .changed, 1.34)
        scroll(0, .ended, 1.35)
        XCTAssertEqual(board.page, 0)
        if checkAnimation {
            RunLoop.main.run(until: Date().addingTimeInterval(0.5))
            XCTAssertEqual(board.visibleOffset, 0, accuracy: 0.1)
        }
        scroll(-160, .began, 2)
        scroll(0, .cancelled, 2.01)
        XCTAssertEqual(board.page, 0)
        launcher.reset()
        XCTAssertEqual(board.visibleOffset, 0, accuracy: 0.1)

        // Warm neighbors and slide rapidly across the whole catalog. A page
        // that never moved should keep the same views throughout the handoff.
        let strip = try XCTUnwrap(board.subviews.first)
        let firstTiles = strip.subviews.compactMap { $0 as? Tile }
        for (index, next) in [1, 2, 3, 2, 1, 0].enumerated() {
            let start = 3 + Double(index) * 0.09
            let dx: CGFloat = next > board.page ? -1 : 1
            scroll(6 * dx, .began, start)
            scroll(48 * dx, .changed, start + 0.025)
            scroll(0, .ended, start + 0.032)
            XCTAssertEqual(board.page, next)
            let resident = Set(strip.subviews.compactMap { ($0 as? Tile)?.id })
            XCTAssertTrue(Set(pages[next]).isSubset(of: resident))
            if checkAnimation { RunLoop.main.run(until: Date().addingTimeInterval(0.055)) }
        }
        XCTAssertTrue(firstTiles.allSatisfy { $0.superview === strip })
        XCTAssertEqual(launcher.lastPage, 0)
    }

    @MainActor
    func testBoardSearchFolderAndReopen() throws {
        _ = NSApplication.shared
        guard let screen = NSScreen.main else { throw XCTSkip("Requires a macOS display") }
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let path = folder.appending(path: "layout.json")
        let library = Library(file: path)
        let ready = expectation(description: "Scan completed")
        library.onChange = { ready.fulfill() }
        library.catalog.refresh()
        wait(for: [ready], timeout: 15)
        library.onChange = nil
        let ids = library.catalog.apps.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count)
        let panel = LauncherPanel(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        let launcher = Launcher(library: library)
        panel.contentView = launcher
        launcher.prepare(for: screen)
        let original = library.arrangement
        let board = launcher.home
        XCTAssertEqual(board.items, original.pages[0])
        XCTAssertEqual(board.grid.capacity, Layout.pageSize)
        func render(_ path: String) throws {
            // Render only this test's views, without screen capture.
            RunLoop.main.run(until: Date().addingTimeInterval(1.3))
            let bitmap = try XCTUnwrap(launcher.bitmapImageRepForCachingDisplay(in: launcher.bounds))
            launcher.cacheDisplay(in: launcher.bounds, to: bitmap)
            let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            try data.write(to: URL(fileURLWithPath: path))
        }
        if let preview = ProcessInfo.processInfo.environment["LAUNCHGRID_PREVIEW"] {
            try render(preview)
            for other in NSScreen.screens where other != screen {
                panel.setFrame(other.frame, display: false)
                launcher.prepare(for: other)
                try render(URL(fileURLWithPath: preview).deletingPathExtension().path + "-\(Int(other.frame.width)).png")
                panel.setFrame(screen.frame, display: false)
                launcher.prepare(for: screen)
            }
        }
        if let folder = original.folders.keys.first {
            launcher.open(folder)
            XCTAssertEqual(launcher.folderBoard.grid.iconSize, board.grid.iconSize)
            XCTAssertEqual(launcher.folderBoard.grid.columns, board.grid.columns)
            XCTAssertEqual(launcher.folderBoard.grid.cellWidth, board.grid.cellWidth, accuracy: 0.5)
            if let preview = ProcessInfo.processInfo.environment["LAUNCHGRID_FOLDER_PREVIEW"] {
                try render(preview)
            }
            launcher.closeFolder(animated: false)
        }
        guard board.pages.count > 1 else { throw XCTSkip("Requires at least two pages of installed apps") }
        launcher.turn(to: 1)
        XCTAssertEqual(launcher.lastPage, 1)
        XCTAssertEqual(board.items, original.pages[1])
        launcher.search.input.stringValue = "Safari"
        launcher.refreshHome()
        XCTAssertEqual(board.items.first, "com.apple.Safari")
        var opened: String?
        launcher.onLaunch = { opened = $0.id }
        launcher.openSelection()
        XCTAssertEqual(opened, "com.apple.Safari")
        launcher.clearSearch()
        XCTAssertEqual(board.page, 1)
        launcher.turn(to: 0)
        let a = board.items[0], b = board.items[1]
        var group: String?
        library.change { group = $0.group(a, onto: b) }
        let folderID = try XCTUnwrap(group)
        launcher.reload()
        launcher.open(folderID)
        XCTAssertTrue(launcher.home.covered)
        XCTAssertTrue(launcher.board === launcher.folderBoard)
        XCTAssertEqual(launcher.board.items, [b, a])
        launcher.escape()
        XCTAssertFalse(launcher.home.covered)
        XCTAssertEqual(try Layout.load(from: path, appIDs: ids), library.arrangement)
        library.undo()
        XCTAssertEqual(try Layout.load(from: path, appIDs: ids), original)
    }
}
