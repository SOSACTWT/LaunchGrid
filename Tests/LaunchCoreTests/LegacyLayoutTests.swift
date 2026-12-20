import XCTest
@testable import LaunchCore

final class LegacyLayoutTests: XCTestCase {
    private func source() throws -> LegacyLayout {
        typealias Row = LegacyDatabase.Row
        return try LegacyLayout(.init(root: 1, rows: [
            Row(id: 1, parent: 0, type: 1, order: 0),
            Row(id: 2, parent: 1, type: 3, order: 0), // empty placeholder
            Row(id: 4, parent: 1, type: 3, order: 2),
            Row(id: 3, parent: 1, type: 3, order: 1),
            Row(id: 5, parent: 3, type: 4, order: 1, bundleID: "B"),
            Row(id: 6, parent: 3, type: 2, order: 0, title: "🧑‍💻"),
            Row(id: 7, parent: 6, type: 3, order: 1),
            Row(id: 8, parent: 6, type: 3, order: 0),
            Row(id: 9, parent: 7, type: 4, order: 0, bundleID: "D"),
            Row(id: 10, parent: 8, type: 4, order: 0, bundleID: "oldID"),
            Row(id: 11, parent: 4, type: 4, order: 0, bundleID: "A"),
            Row(id: 12, parent: 4, type: 4, order: 1, bundleID: "A"),
            Row(id: 13, parent: 4, type: 4, order: 2, title: "Removed", bundleID: "gone"),
            Row(id: 14, parent: 99, type: 3, order: 0),
            Row(id: 15, parent: 14, type: 4, order: 0, bundleID: "version")
        ]))
    }

    func testOrderedPagesFoldersAliasesMissingAndAdditionalApps() throws {
        let layout = try source()
        XCTAssertFalse(layout.applications.contains { $0.bundleID == "version" })
        let plan = try layout.preview(installed: ["A", "B", "C", "D", "E", "version"],
                                      aliases: ["oldID": "C"], paths: ["D": "/Shared/D.app"])
        let folder = try XCTUnwrap(plan.layout.folders.first)
        XCTAssertEqual(folder.value.name, "🧑‍💻")
        XCTAssertEqual(folder.value.appIDs, ["C", "D"])
        XCTAssertEqual(folder.value.pages, [["C"], ["D"]])
        XCTAssertEqual(plan.layout.pages, [[folder.key, "B"], ["A"], ["E", "version"]])
        XCTAssertEqual(plan.matched, 4)
        XCTAssertEqual(plan.originalPages, 2)
        XCTAssertEqual(plan.skipped, ["Removed"])
        XCTAssertEqual(plan.added, ["E", "version"])
        XCTAssertEqual(plan.layout.supplementalPaths, ["D": "/Shared/D.app"])
    }

    func testSparseFolderPagesKeepTheirOrderWhenAnAppIsMissing() throws {
        typealias Row = LegacyDatabase.Row
        var rows = [
            Row(id: 2, parent: 1, type: 3, order: 0),
            Row(id: 3, parent: 2, type: 2, order: 0, title: "Utilities"),
            Row(id: 4, parent: 3, type: 3, order: 1),
            Row(id: 5, parent: 3, type: 3, order: 0)
        ]
        let ids = (0..<62).map { "app-\($0)" }
        for i in ids.indices.reversed() {
            let firstPage = i < 34
            rows.append(Row(id: Int64(i + 6), parent: firstPage ? 5 : 4, type: 4,
                            order: firstPage ? i : i - 34, bundleID: ids[i]))
        }
        let old = try LegacyLayout(.init(root: 1, rows: rows))
        let installed = ids.filter { $0 != ids[10] }
        let plan = try old.preview(installed: installed.reversed())
        let folder = try XCTUnwrap(plan.layout.folders.values.first)
        XCTAssertEqual(folder.pages, [Array(installed.prefix(33)), Array(ids.suffix(28))])
        XCTAssertEqual(plan.skipped, [ids[10]])
        XCTAssertEqual(folder.pageCapacity, 35)
        let secondOnly = try old.preview(installed: Array(ids.suffix(28)))
        XCTAssertEqual(secondOnly.layout.folders.values.first?.pages, [Array(ids.suffix(28))])
    }

    func testFolderWithoutPageRowsKeepsSiblingsTogether() throws {
        let old = try LegacyLayout(.init(root: 1, rows: [
            .init(id: 2, parent: 1, type: 3, order: 0),
            .init(id: 3, parent: 2, type: 2, order: 0),
            .init(id: 4, parent: 3, type: 4, order: 1, bundleID: "B"),
            .init(id: 5, parent: 3, type: 4, order: 0, bundleID: "A")
        ]))
        let plan = try old.preview(installed: ["B", "A"])
        XCTAssertEqual(plan.layout.folders.values.first?.pages, [["A", "B"]])
    }

    func testExactMatchesWinAndSingleAppFoldersCollapse() throws {
        let plan = try source().preview(installed: ["A", "B", "D"], aliases: ["oldID": "A"])
        XCTAssertEqual(plan.layout.pages, [["D", "B"], ["A"]])
        XCTAssertTrue(plan.layout.folders.isEmpty)
    }

    func testRejectsEmptyAndUnmatchedImports() throws {
        XCTAssertThrowsError(try LegacyLayout(.init(root: 2, rows: [])))
        XCTAssertThrowsError(try source().preview(installed: ["unrelated"]))
    }
}
