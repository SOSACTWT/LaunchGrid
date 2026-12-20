import Foundation
import LaunchCore
import SQLite3
import XCTest

final class LegacyDatabaseTests: XCTestCase {
    private func withFixture(_ test: (URL, OpaquePointer) throws -> Void) throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appending(path: UUID().uuidString)
        try fm.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: dir) }
        let url = dir.appending(path: "db")
        var connection: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &connection), SQLITE_OK)
        let db = try XCTUnwrap(connection)
        defer { sqlite3_close(db) }
        try test(url, db)
    }

    private func createTables(_ db: OpaquePointer) {
        let schema = """
            CREATE TABLE dbinfo (key TEXT, value TEXT);
            CREATE TABLE items (rowid INTEGER PRIMARY KEY, type INTEGER, parent_id INTEGER, ordering INTEGER);
            CREATE TABLE groups (item_id INTEGER PRIMARY KEY, title TEXT);
            CREATE TABLE apps (item_id INTEGER PRIMARY KEY, title TEXT, bundleid TEXT);
            INSERT INTO dbinfo VALUES ('launchpad_version_root', '1'), ('launchpad_root', '7');
            INSERT INTO items VALUES (7,1,0,0), (11,3,7,0), (15,2,11,1), (21,3,15,0),
                                     (23,4,21,1), (28,4,21,0);
            INSERT INTO groups VALUES (15,'开发 👩‍💻');
            INSERT INTO apps VALUES (23,'App B','org.example.B'),(28,'App A','org.example.A');
            """
        XCTAssertEqual(sqlite3_exec(db, schema, nil, nil, nil), SQLITE_OK)
    }

    func testReadsCommittedWALWithoutChangingAnyOriginalFile() throws {
        try withFixture { url, db in
            XCTAssertEqual(sqlite3_exec(db, "PRAGMA journal_mode=WAL; PRAGMA wal_autocheckpoint=0;",
                                        nil, nil, nil), SQLITE_OK)
            createTables(db)
            XCTAssertEqual(sqlite3_exec(db, """
                ALTER TABLE apps ADD COLUMN bookmark BLOB;
                UPDATE apps SET bookmark = X'0001FF00' WHERE item_id=28;
                """, nil, nil, nil), SQLITE_OK)
            let files = ["", "-wal", "-shm"].map { URL(fileURLWithPath: url.path + $0) }
            let before = try files.map { try Data(contentsOf: $0) }
            XCTAssertFalse(before[1].isEmpty)
            let result = try LegacyDatabase.read(at: url)
            XCTAssertEqual(result.root, 7)
            XCTAssertEqual(result.rows.first(where: { $0.id == 15 })?.title, "开发 👩‍💻")
            let apps = result.rows.filter { $0.parent == 21 }
            XCTAssertEqual(apps.map(\.id), [28, 23])
            XCTAssertEqual(apps.map(\.order), [0, 1])
            XCTAssertEqual(apps.map(\.type), [4, 4])
            XCTAssertEqual(apps.compactMap(\.bundleID), ["org.example.A", "org.example.B"])
            XCTAssertEqual(apps.first?.title, "App A")
            XCTAssertEqual(apps.first?.bookmark, Data([0, 1, 255, 0]))
            XCTAssertNil(apps.last?.bookmark)
            XCTAssertEqual(try files.map { try Data(contentsOf: $0) }, before)
        }
    }

    func testStandaloneCopyHasNoNewSidecars() throws {
        try withFixture { url, db in
            createTables(db)
            let rows = try LegacyDatabase.read(at: url).rows
            XCTAssertEqual(rows.count, 6)
            XCTAssertTrue(rows.allSatisfy { $0.bookmark == nil })
            let names = try FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path)
            XCTAssertEqual(names, ["db"])
        }
    }

    func testMissingDatabaseIsNotCreatedAndInvalidSourceIsRejected() throws {
        try withFixture { url, db in
            let absent = url.deletingLastPathComponent().appending(path: "missing")
            XCTAssertThrowsError(try LegacyDatabase.read(at: absent))
            XCTAssertFalse(FileManager.default.fileExists(atPath: absent.path))
            XCTAssertThrowsError(try LegacyDatabase.read(at: url))
            createTables(db)
            XCTAssertEqual(sqlite3_exec(db, "UPDATE dbinfo SET value='x' WHERE key='launchpad_root'",
                                        nil, nil, nil), SQLITE_OK)
            XCTAssertThrowsError(try LegacyDatabase.read(at: url))
        }
    }
}
