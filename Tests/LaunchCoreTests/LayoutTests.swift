import Foundation
@testable import LaunchCore
import XCTest

final class LayoutTests: XCTestCase {
    private let ids = (0..<72).map { "app-\($0)" }

    private func importedFolder(_ pages: [[String]], extra: [String] = []) -> Layout {
        Layout(importedPages: [["f"] + extra], folders: ["f": Folder(name: "Tools", legacyPages: pages)],
               installed: pages.flatMap { $0 } + extra, paths: [:])
    }

    func testLegacyFolderKeepsSparsePagesThroughSaveReconcileAndExtraction() throws {
        let initial = importedFolder([["a", "b", "c"], ["d", "e"], ["f1", "g"]])
        XCTAssertEqual(initial.folders["f"]?.pageCapacity, 35)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try initial.save(to: url)
        var layout = try Layout.load(from: url, appIDs: ["g", "e", "d", "c", "a"])
        XCTAssertEqual(layout.folders["f"]?.pages, [["a", "c"], ["d", "e"], ["g"]])
        XCTAssertTrue(layout.move("a", toPage: 0, index: 1))
        XCTAssertEqual(layout.folders["f"]?.pages, [["c"], ["d", "e"], ["g"]])
        layout.reconcile(appIDs: ["c", "g", "a"])
        XCTAssertEqual(layout.folders["f"]?.pages, [["c"], ["g"]])
        XCTAssertTrue(layout.move("g", toPage: 0, index: 0))
        XCTAssertEqual(layout.pages, [["g", "c", "a"]])
        XCTAssertTrue(layout.folders.isEmpty)
    }

    func testFolderDropUsesOriginalPageAndFinalSlot() {
        var layout = importedFolder([["a"], ["b", "c", "d"], ["e"]], extra: ["x"])
        let original = layout
        XCTAssertFalse(layout.move("x", into: "f", toPage: 4, index: 0))
        XCTAssertFalse(layout.move("a", into: "f", toPage: -1, index: 0))
        XCTAssertTrue(layout.move("a", into: "f", index: 0))
        XCTAssertEqual(layout, original)
        XCTAssertTrue(layout.move("b", into: "f", toPage: 1, index: 2))
        XCTAssertEqual(layout.folders["f"]?.pages, [["a"], ["c", "d", "b"], ["e"]])
        XCTAssertTrue(layout.move("a", into: "f", toPage: 1, index: 1))
        XCTAssertEqual(layout.folders["f"]?.pages, [["c", "a", "d", "b"], ["e"]])
        XCTAssertTrue(layout.move("b", into: "f", toPage: 1, index: 0))
        XCTAssertEqual(layout.group("x", onto: "f"), "f")
        XCTAssertEqual(layout.folders["f"]?.pages, [["c", "a", "d"], ["b", "e", "x"]])
    }

    func testFolderOverflowAndAppendAfterFullPage() {
        var layout = importedFolder([Array(ids[0..<35]), Array(ids[35..<70])], extra: Array(ids[70...]))
        XCTAssertEqual(layout.group(ids[70], onto: "f"), "f")
        XCTAssertEqual(layout.folders["f"]?.pages.map(\.count), [35, 35, 1])
        XCTAssertTrue(layout.move(ids[71], into: "f", toPage: 0, index: 1))
        XCTAssertEqual(layout.folders["f"]?.pages, [
            [ids[0], ids[71]] + Array(ids[1..<34]), Array(ids[34..<69]), [ids[69], ids[70]]
        ])
    }

    func testOversizedLegacyPageSplitsWithoutConsumingNextPage() {
        let layout = importedFolder([Array(ids[0..<40]), Array(ids[40...])])
        XCTAssertEqual(layout.folders["f"]?.pages, [
            Array(ids[0..<35]), Array(ids[35..<40]), Array(ids[40...])
        ])
    }

    func testOldFlatFolderJSONUsesFullGridWithoutReordering() throws {
        let data = Data("""
        {
          "pages": [["f"]],
          "folders": {"f": {"name":"Tools","appIDs":["0","1","2","3","4","5","6","7","8","9","10","11","12","13","14","15","16"]}}
        }
        """.utf8)
        var layout = try JSONDecoder().decode(Layout.self, from: data)
        XCTAssertEqual(layout.folders["f"]?.pageCapacity, 35)
        XCTAssertEqual(layout.folders["f"]?.pages, [(0...16).map(String.init)])
        XCTAssertTrue(layout.move("0", into: "f", toPage: 0, index: 15))
        XCTAssertEqual(layout.folders["f"]?.pages, [(1...15).map(String.init) + ["0", "16"]])
    }

    func testPagingAndReconciliationPreserveManualBreaks() {
        var layout = Layout()
        XCTAssertEqual(layout.pages, [[]])
        layout.reconcile(appIDs: ids + ["", ids[0]])
        XCTAssertEqual(layout.pages.map(\.count), [35, 35, 2])
        XCTAssertTrue(layout.move(ids[0], toPage: 3, index: 34))
        XCTAssertEqual(layout.pages.map(\.count), [34, 35, 2, 1])
        layout.reconcile(appIDs: ["new"] + ids.reversed())
        XCTAssertEqual(layout.pages[0], Array(ids[1..<35]))
        XCTAssertEqual(layout.pages[3], [ids[0], "new"])
        layout.reconcile(appIDs: [])
        XCTAssertEqual(layout.pages, [[]])
    }

    func testDragUsesFinalSlotAndCascadesOverflowAcrossFullPages() {
        var layout = Layout(appIDs: ids)
        XCTAssertTrue(layout.move(ids[70], toPage: 0, index: 1))
        XCTAssertEqual(layout.pages[0], [ids[0], ids[70]] + Array(ids[1..<34]))
        XCTAssertEqual(layout.pages[1], Array(ids[34..<69]))
        XCTAssertEqual(layout.pages[2], [ids[69], ids[71]])
        XCTAssertTrue(layout.move(ids[70], toPage: 0, index: 34))
        XCTAssertEqual(layout.pages[0], Array(ids[0..<34]) + [ids[70]])
        XCTAssertTrue(layout.move(ids[70], toPage: 0, index: 0))
        XCTAssertEqual(layout.pages[0], [ids[70]] + Array(ids[0..<34]))
    }

    func testDestinationPageAddressedBeforeEmptyPagesAreRemoved() {
        var layout = Layout(appIDs: ["a", "b", "c"])
        layout.move("a", toPage: 1, index: 0)
        layout.move("b", toPage: 2, index: 0)
        XCTAssertEqual(layout.pages, [["c"], ["a"], ["b"]])
        layout.move("c", toPage: 2, index: 1)
        XCTAssertEqual(layout.pages, [["a"], ["b", "c"]])
    }

    func testFolderCreationRenameReorderAndExtraction() throws {
        var layout = Layout(appIDs: ["a", "b", "c", "d"])
        let folder = try XCTUnwrap(layout.group("a", onto: "c"))
        XCTAssertEqual(layout.pages, [["b", folder, "d"]])
        XCTAssertEqual(layout.folders[folder]?.appIDs, ["c", "a"])
        XCTAssertEqual(layout.group("b", onto: folder), folder)
        XCTAssertTrue(layout.rename(folder, to: "  开发工具\n"))
        XCTAssertEqual(layout.folders[folder]?.name, "开发工具")
        XCTAssertTrue(layout.move("c", into: folder, index: 2))
        XCTAssertEqual(layout.folders[folder]?.appIDs, ["a", "b", "c"])
        XCTAssertTrue(layout.move("b", toPage: 0, index: 0))
        XCTAssertEqual(layout.folders[folder]?.appIDs, ["a", "c"])
        XCTAssertTrue(layout.move("a", toPage: 1, index: 0))
        XCTAssertTrue(layout.folders.isEmpty)
        XCTAssertEqual(layout.pages, [["b", "c", "d"], ["a"]])
    }

    func testMovingBetweenFoldersAndGroupingFromInsideOne() throws {
        var layout = Layout(appIDs: ["a", "b", "c", "d", "e"])
        let first = try XCTUnwrap(layout.group("b", onto: "a"))
        let second = try XCTUnwrap(layout.group("d", onto: "c"))
        XCTAssertTrue(layout.move("a", into: second, index: 1))
        XCTAssertNil(layout.folders[first])
        XCTAssertEqual(layout.pages, [["b", second, "e"]])
        XCTAssertEqual(layout.folders[second]?.appIDs, ["c", "a", "d"])
        let third = try XCTUnwrap(layout.group("a", onto: "e"))
        XCTAssertEqual(layout.folders[third]?.appIDs, ["e", "a"])
        XCTAssertEqual(layout.folders[second]?.appIDs, ["c", "d"])
        XCTAssertTrue(layout.move(third, toPage: 0, index: 0))
        XCTAssertEqual(layout.pages, [[third, "b", second]])
    }

    func testReorderInTwoAppFolderAndExtractOntoFullPage() throws {
        var layout = Layout(appIDs: Array(ids.prefix(36)))
        let folder = try XCTUnwrap(layout.group(ids[35], onto: ids[0]))
        XCTAssertTrue(layout.move(ids[35], into: folder, index: 0))
        XCTAssertEqual(layout.folders[folder]?.appIDs, [ids[35], ids[0]])
        XCTAssertTrue(layout.move(ids[35], toPage: 0, index: 34))
        XCTAssertTrue(layout.folders.isEmpty)
        XCTAssertEqual(layout.pages, [Array(ids[0..<34]) + [ids[35]], [ids[34]]])
    }

    func testInvalidDropsAndNestedFoldersLeaveLayoutIntact() throws {
        var layout = Layout(appIDs: ["a", "b", "c", "d", "e"])
        let first = try XCTUnwrap(layout.group("b", onto: "a"))
        let second = try XCTUnwrap(layout.group("d", onto: "c"))
        let before = layout
        XCTAssertFalse(layout.move("a", toPage: 9, index: 0))
        XCTAssertFalse(layout.move("a", toPage: -1, index: 0))
        XCTAssertFalse(layout.move("missing", toPage: 0, index: 0))
        XCTAssertFalse(layout.move(first, into: second, index: 0))
        XCTAssertFalse(layout.move("e", into: "missing", index: 0))
        XCTAssertNil(layout.group(first, onto: second))
        XCTAssertNil(layout.group(first, onto: "e"))
        XCTAssertNil(layout.group("e", onto: "e"))
        XCTAssertNil(layout.group("e", onto: "c"))
        XCTAssertNil(layout.makeFolder(appIDs: ["e", first], name: "bad"))
        XCTAssertFalse(layout.rename(first, to: "  \n"))
        XCTAssertEqual(layout, before)
    }

    func testInitialUtilitiesGroupPacksPagesAndSurvivesAppChanges() throws {
        var layout = Layout(appIDs: ids)
        let members = [ids[2], ids[10], ids[40], ids[71]]
        let folder = try XCTUnwrap(layout.makeFolder(appIDs: members, name: "实用工具"))
        XCTAssertEqual(layout.folders[folder]?.appIDs, members)
        XCTAssertEqual(layout.pages[0][2], folder)
        XCTAssertEqual(layout.pages.map(\.count), [35, 34])
        layout.reconcile(appIDs: ids.filter { $0 != ids[40] })
        XCTAssertEqual(layout.folders[folder]?.appIDs, [ids[2], ids[10], ids[71]])
        layout.reconcile(appIDs: [ids[0], ids[71], "new"])
        XCTAssertTrue(layout.folders.isEmpty)
        XCTAssertEqual(layout.pages, [[ids[0], ids[71], "new"]])
    }

    func testLoadSaveReconcileAndInvalidFile() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("store/layout.json")
        var layout = try Layout.load(from: file, appIDs: ["a", "b", "c"])
        XCTAssertEqual(layout.pages, [["a", "b", "c"]])
        let id = try XCTUnwrap(layout.group("a", onto: "b", name: "常用"))
        layout.move("c", toPage: 1, index: 0)
        try layout.save(to: file)
        XCTAssertEqual(try Layout.load(from: file, appIDs: ["b", "a", "c"]), layout)
        let refreshed = try Layout.load(from: file, appIDs: ["d", "b", "a"])
        XCTAssertEqual(refreshed.pages, [[id, "d"]])
        XCTAssertEqual(refreshed.folders[id]?.appIDs, ["b", "a"])
        try Data("corrupt".utf8).write(to: file)
        XCTAssertThrowsError(try Layout.load(from: file, appIDs: ["a"]))
    }

    func testReconciliationRemovesDuplicatesAndOrphanedFolders() throws {
        let data = Data("""
        {
          "pages": [["a", "f", "f", "d"], [], ["c", "removed"]],
          "folders": {
            "f": {"name":"Tools", "appIDs":["a","b","b","c"]},
            "orphan": {"name":"Other", "appIDs":["e","f"]}
          }
        }
        """.utf8)
        var layout = try JSONDecoder().decode(Layout.self, from: data)
        layout.reconcile(appIDs: ["a", "b", "c", "d", "e"])
        XCTAssertEqual(layout.pages, [["a", "f", "d", "e"]])
        XCTAssertEqual(layout.folders.count, 1)
        XCTAssertEqual(layout.folders["f"]?.appIDs, ["b", "c"])
    }
}
