import AppKit
import XCTest
import LaunchCore
@testable import LaunchPad

final class RestorationTests: XCTestCase {
    private func loadedLibrary(_ file: URL) throws -> Library {
        let library = Library(file: file)
        let ready = expectation(description: "Application catalog ready")
        library.onChange = { ready.fulfill() }
        library.catalog.refresh()
        wait(for: [ready], timeout: 15)
        library.onChange = nil
        guard library.ready else { throw Library.RestoreError.outdated }
        return library
    }

    @MainActor
    func testRestoredFolderPreviewPagingAndDrag() throws {
        _ = NSApplication.shared
        guard let screen = NSScreen.main else { throw XCTSkip("Requires a macOS display") }
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appending(path: "layout.json")
        let library = try loadedLibrary(file)
        let ids = library.catalog.baseApps.prefix(37).map(\.id)
        guard ids.count == 37 else { throw XCTSkip("Requires 37 installed apps") }
        var rows: [LegacyDatabase.Row] = [
            .init(id: 2, parent: 1, type: 3, order: 0),
            .init(id: 3, parent: 2, type: 2, order: 0, title: "工具"),
            .init(id: 4, parent: 3, type: 3, order: 0),
            .init(id: 5, parent: 3, type: 3, order: 1)
        ]
        for i in ids.indices {
            rows.append(.init(id: Int64(6 + i), parent: i < 34 ? 4 : 5, type: 4,
                              order: i % 34, bundleID: ids[i]))
        }
        let plan = try Restoration(source: .init(root: 1, rows: rows), base: library.catalog.baseApps)
        let text = RestoreDialog.contents(plan).string
        XCTAssertTrue(text.contains("工具    2 页 · 37 个应用"))
        XCTAssertTrue(text.contains("第 1 页（34 个）"))
        XCTAssertTrue(text.contains("第 2 页（3 个）"))
        try library.apply(plan)
        let folderID = try XCTUnwrap(library.arrangement.folders.keys.first)
        let panel = LauncherPanel(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        let launcher = Launcher(library: library)
        panel.contentView = launcher
        launcher.prepare(for: screen)
        launcher.open(folderID)
        let board = launcher.folderBoard
        XCTAssertEqual(board.grid.capacity, 35)
        XCTAssertEqual(board.dots.count, 2)
        XCTAssertEqual(board.items, Array(ids.prefix(34)))
        let icon = board.grid.icon(33)
        XCTAssertEqual(board.hit(CGPoint(x: icon.midX, y: icon.midY)), ids[33])
        launcher.handleScroll(dx: -180, dy: 0, phase: .began, precise: true, time: 1)
        launcher.handleScroll(dx: 0, dy: 0, phase: .ended, precise: true, time: 1.04)
        XCTAssertEqual(board.dots.page, 1)
        XCTAssertEqual(board.items, Array(ids.suffix(3)))
        XCTAssertEqual(launcher.home.page, 0)

        // Move the last app of page one to the second slot of the short page.
        board.turn(to: 0, animated: false)
        func mouse(_ type: NSEvent.EventType, _ point: CGPoint) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: type, location: board.convert(point, to: nil),
                modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 1))
        }
        launcher.mouseDown(with: try mouse(.leftMouseDown, CGPoint(x: icon.midX, y: icon.midY)))
        launcher.mouseDragged(with: try mouse(.leftMouseDragged, CGPoint(x: icon.midX + 12, y: icon.midY)))
        board.turn(to: 1, animated: false)
        let target = board.grid.icon(1)
        launcher.mouseUp(with: try mouse(.leftMouseUp, CGPoint(x: target.minX, y: target.midY)))
        let expected = [Array(ids.prefix(33)), [ids[34], ids[33], ids[35], ids[36]]]
        XCTAssertEqual(board.pages, expected)
        XCTAssertEqual(try loadedLibrary(file).arrangement.folders[folderID]?.pages, expected)
        library.undo()
        XCTAssertEqual(library.arrangement, plan.preview.layout)
    }

    @MainActor
    func testPreviewApplyBackupAndUndo() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appending(path: "layout.json")
        let library = try loadedLibrary(file)
        let before = library.arrangement
        let data = try Data(contentsOf: file)
        let ids = library.catalog.baseApps.prefix(2).map(\.id)
        guard ids.count == 2 else { throw XCTSkip("Requires two local apps") }
        let source = LegacyDatabase.Snapshot(root: 1, rows: [
            .init(id: 2, parent: 1, type: 3, order: 0),
            .init(id: 3, parent: 2, type: 2, order: 0, title: "旅行 🚆"),
            .init(id: 4, parent: 3, type: 3, order: 0),
            .init(id: 5, parent: 4, type: 4, order: 0, bundleID: ids[1]),
            .init(id: 6, parent: 4, type: 4, order: 1, bundleID: ids[0])
        ])
        let plan = try Restoration(source: source, base: library.catalog.baseApps)
        XCTAssertEqual(library.arrangement, before)
        XCTAssertEqual(try Data(contentsOf: file), data)
        XCTAssertFalse(library.hasBackup)
        XCTAssertTrue(RestoreDialog.contents(plan).string.contains("旅行 🚆"))
        try library.apply(plan)
        XCTAssertTrue(library.hasBackup)
        XCTAssertEqual(library.arrangement.folders.values.first?.appIDs, ids.reversed())
        XCTAssertThrowsError(try library.apply(plan))
        try library.restoreBackup()
        XCTAssertEqual(library.arrangement, before)
        library.undo()
        XCTAssertEqual(library.arrangement, plan.preview.layout)
        XCTAssertEqual(try loadedLibrary(file).arrangement, plan.preview.layout)
    }

    // Opt in to a read-only verification of this Mac's Launchpad. Only the
    // isolated temporary library receives writes. No app names in the log.
    @MainActor
    func testLocalLaunchpadWhenRequested() throws {
        guard ProcessInfo.processInfo.environment["LAUNCHGRID_CHECK_LEGACY"] == "1" else { return }
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appending(path: "layout.json")
        let library = try loadedLibrary(file)
        let old = library.arrangement
        let plan = try Restoration.fromSystem(base: library.catalog.baseApps)
        print(plan.summary)
        let preview = plan.preview
        print("Restored folder pages", preview.layout.pages.joined().compactMap { preview.layout.folders[$0]?.pages.map(\.count) })
        print("Page sizes", preview.layout.pages.map(\.count))
        XCTAssertEqual(old, library.arrangement)
        XCTAssertFalse(library.hasBackup)
        try library.apply(plan)
        XCTAssertEqual(Set(library.catalog.apps.map(\.id)).count, preview.matched + preview.added.count)
        let reloaded = try loadedLibrary(file)
        XCTAssertEqual(reloaded.arrangement, preview.layout)
        try reloaded.restoreBackup()
        XCTAssertEqual(reloaded.arrangement, old)
        XCTAssertEqual(reloaded.catalog.apps, reloaded.catalog.baseApps)
    }
}
