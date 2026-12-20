import XCTest
@testable import ShortcutSupport

final class RecoveryLeaseTests: XCTestCase {
    func testOrphanedSessionIsRepairedBeforeRearmAndOldRecordIsCleared() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        var lease = try XCTUnwrap(RecoveryLease(url: url))
        XCTAssertTrue(lease.arm([.pinch, .keyboard]))
        XCTAssertNil(RecoveryLease(url: url, retries: 0))
        lease.close()
        var repairs = 0
        lease = try XCTUnwrap(RecoveryLease(url: url))
        XCTAssertFalse(lease.arm(.keyboard))
        XCTAssertFalse(lease.recover { _ in false })
        XCTAssertTrue(lease.recover { plan in
            repairs += 1
            XCTAssertEqual(plan, [.keyboard, .pinch])
            return true
        })
        XCTAssertTrue(lease.recover { _ in XCTFail(); return false })
        XCTAssertEqual(repairs, 1)
        XCTAssertTrue(lease.arm(.keyboard))
        XCTAssertTrue(lease.clear())
        XCTAssertTrue(lease.recover { _ in XCTFail(); return false })
        lease.close()
    }

    func testUnexpectedRecordNeverAuthorizesRestoration() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try Data([255]).write(to: url)
        let lease = try XCTUnwrap(RecoveryLease(url: url))
        XCTAssertFalse(lease.recover { _ in XCTFail(); return true })
        XCTAssertFalse(lease.arm(.pinch))
    }
}
