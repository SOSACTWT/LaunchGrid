import AppKit
import XCTest
@testable import LaunchPad

final class EditingTests: XCTestCase {
    @MainActor
    func testLongPressEditingSearchDragAndCancellation() throws {
        _ = NSApplication.shared
        guard let screen = NSScreen.main else { throw XCTSkip("Requires a display") }
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appending(path: "test.json")
        let library = Library(file: file)
        let ready = expectation(description: "Application catalog ready")
        library.onChange = { ready.fulfill() }
        library.catalog.refresh()
        wait(for: [ready], timeout: 15)
        library.onChange = nil
        guard library.arrangement.pages.count > 1 else { throw XCTSkip("Requires multiple pages") }
        let panel = LauncherPanel(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        let launcher = Launcher(library: library)
        panel.contentView = launcher
        launcher.prepare(for: screen)
        let original = library.arrangement
        let bytes = try Data(contentsOf: file)
        let board = launcher.home
        var launches = 0
        launcher.onLaunch = { _ in launches += 1 }
        func mouse(_ type: NSEvent.EventType, slot: Int, left: Bool = false) throws -> NSEvent {
            let icon = board.grid.icon(slot)
            let point = CGPoint(x: left ? icon.minX : icon.midX, y: icon.midY)
            return try XCTUnwrap(NSEvent.mouseEvent(with: type, location: board.convert(point, to: nil),
                modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 1))
        }
        launcher.mouseDown(with: try mouse(.leftMouseDown, slot: 0))
        launcher.holdTimer?.fire()
        launcher.mouseUp(with: try mouse(.leftMouseUp, slot: 0))
        XCTAssertEqual(launches, 0)
        XCTAssertTrue(board.editing)
        XCTAssertEqual(launcher.editMode, .held)
        let tile = try XCTUnwrap(board.subviews.first?.subviews.compactMap { $0 as? Tile }.first)
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            XCTAssertNotNil(tile.layer?.animation(forKey: "wiggle"))
        }
        launcher.escape()
        XCTAssertNil(tile.layer?.animation(forKey: "wiggle"))
        XCTAssertFalse(board.editing)
        launcher.mouseDown(with: try mouse(.leftMouseDown, slot: 0))
        launcher.mouseUp(with: try mouse(.leftMouseUp, slot: 0))
        XCTAssertEqual(launches, 1)
        XCTAssertNil(launcher.holdTimer)
        XCTAssertEqual(try Data(contentsOf: file), bytes)

        func flags(_ modifiers: NSEvent.ModifierFlags, key: UInt16 = 58) throws {
            launcher.flagsChanged(with: try XCTUnwrap(NSEvent.keyEvent(with: .flagsChanged,
                location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: panel.windowNumber,
                context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: key)))
        }
        try flags([.control, .option])
        try flags([.option], key: 59)
        XCTAssertEqual(launcher.editMode, .off)
        try flags([.option])
        XCTAssertTrue(board.editing)
        launcher.mouseDown(with: try mouse(.leftMouseDown, slot: 0))
        try flags([])
        launcher.mouseUp(with: try mouse(.leftMouseUp, slot: 0))
        XCTAssertFalse(board.editing)
        XCTAssertEqual(launches, 1)

        // A search drag returns to the page where the user started typing.
        launcher.turn(to: 1)
        launcher.search.input.stringValue = "Safari"
        launcher.refreshHome()
        let result = try XCTUnwrap(board.items.first)
        XCTAssertEqual(board.page, 0)
        launcher.mouseDown(with: try mouse(.leftMouseDown, slot: 0))
        launcher.mouseDragged(with: try mouse(.leftMouseDragged, slot: 2, left: true))
        XCTAssertFalse(launcher.searching)
        XCTAssertEqual(board.page, 1)
        XCTAssertEqual(launcher.ghost?.id, result)
        launcher.escape()
        XCTAssertNil(launcher.ghost)
        XCTAssertEqual(library.arrangement, original)
        XCTAssertEqual(try Data(contentsOf: file), bytes)

        launcher.search.input.stringValue = "Safari"
        launcher.refreshHome()
        launcher.mouseDown(with: try mouse(.leftMouseDown, slot: 0))
        launcher.mouseDragged(with: try mouse(.leftMouseDragged, slot: 2, left: true))
        launcher.mouseUp(with: try mouse(.leftMouseUp, slot: 2, left: true))
        XCTAssertEqual(library.arrangement.pages[1][2], result)
        XCTAssertEqual(launches, 1)
        library.undo()
        XCTAssertEqual(library.arrangement, original)

        // A folder springs open on hover without changing the saved layout.
        launcher.lastPage = 0
        launcher.reload()
        let folderIndex = try XCTUnwrap(board.items.firstIndex(where: { original.folders[$0] != nil }))
        let folderID = board.items[folderIndex]
        let source = board.items[0]
        launcher.mouseDown(with: try mouse(.leftMouseDown, slot: 0))
        launcher.mouseDragged(with: try mouse(.leftMouseDragged, slot: folderIndex))
        let hover = try XCTUnwrap(launcher.hoverTimer)
        hover.fire()
        XCTAssertEqual(launcher.folderID, folderID)
        XCTAssertEqual(library.arrangement, original)
        let target = launcher.folderBoard.grid.icon(1)
        let point = launcher.folderBoard.convert(CGPoint(x: target.minX, y: target.midY), to: nil)
        launcher.mouseUp(with: try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseUp, location: point,
            modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber, context: nil,
            eventNumber: 0, clickCount: 1, pressure: 1)))
        XCTAssertEqual(library.arrangement.folders[folderID]?.appIDs[1], source)
        XCTAssertNil(launcher.hoverTimer)
        library.undo()
        XCTAssertEqual(library.arrangement, original)
    }
}
