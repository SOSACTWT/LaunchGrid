import XCTest
@testable import LaunchCore

final class DragPreviewTests: XCTestCase {
    func testReorderingOnlyMovesTilesBetweenSourceAndGap() {
        XCTAssertEqual(DragPreview.slots(count: 5, source: 1, insertion: 3, capacity: 5),
                       [0, nil, 1, 2, 4])
        XCTAssertEqual(DragPreview.slots(count: 5, source: 3, insertion: 1, capacity: 5),
                       [0, 2, 3, nil, 4])
        XCTAssertEqual(DragPreview.slots(count: 5, source: 2, insertion: 2, capacity: 5),
                       [0, 1, nil, 3, 4])
    }

    func testIncomingTileDisplacesLastTileOnlyOnFullPage() {
        XCTAssertEqual(DragPreview.slots(count: 3, source: nil, insertion: 1, capacity: 4),
                       [0, 2, 3])
        XCTAssertEqual(DragPreview.slots(count: 4, source: nil, insertion: 1, capacity: 4),
                       [0, 2, 3, nil])
        XCTAssertEqual(DragPreview.slots(count: 3, source: nil, insertion: 3, capacity: 4),
                       [0, 1, 2])
        XCTAssertEqual(DragPreview.slots(count: 0, source: nil, insertion: 0, capacity: 4), [])
    }

    func testFullPagePreviewMatchesCommittedMoveIncludingDropBelowGrid() {
        let ids = (0...Layout.pageSize).map(String.init)
        let original = Layout(appIDs: ids)
        let page = original.pages[0]
        for id in ids {
            for insertion in 0...Layout.pageSize {
                var layout = original
                XCTAssertTrue(layout.move(id, toPage: 0, index: insertion))
                let expected = page.map { $0 == id ? nil : layout.pages[0].firstIndex(of: $0) }
                let result = DragPreview.slots(count: page.count, source: page.firstIndex(of: id),
                                               insertion: insertion, capacity: Layout.pageSize)
                XCTAssertEqual(result, expected)
            }
        }
    }
}
