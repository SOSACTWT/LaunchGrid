import Darwin
import Foundation
import SQLite3

/// Read only the old Launchpad hierarchy. Never ask SQLite to open Dock's
/// original files, as even a read-only WAL connection can change its -shm.
public enum LegacyDatabase {
    public struct Row: Sendable {
        public let id: Int64
        public let parent: Int64
        public let type: Int
        public let order: Int
        public let title: String?
        public let bundleID: String?
        public let bookmark: Data?

        public init(id: Int64, parent: Int64, type: Int, order: Int,
                    title: String? = nil, bundleID: String? = nil, bookmark: Data? = nil) {
            self.id = id
            self.parent = parent
            self.type = type
            self.order = order
            self.title = title
            self.bundleID = bundleID
            self.bookmark = bookmark
        }
    }

    public struct Snapshot: Sendable {
        public let root: Int64
        public let rows: [Row]

        public init(root: Int64, rows: [Row]) {
            self.root = root
            self.rows = rows
        }
    }

    private enum Failure: LocalizedError {
        case missing, inaccessible, changing, incompatible, temporaryCopy

        var errorDescription: String? {
            switch self {
            case .missing: return "未找到旧版启动台数据库。系统升级或清理缓存后，旧布局可能已被移除。"
            case .inaccessible: return "无法读取旧版启动台数据库，请检查文件和读取权限。"
            case .changing: return "旧版启动台数据库正在更新，请稍后重试。"
            case .incompatible: return "无法识别旧版启动台布局。请检查数据库和配套的 db-wal 文件是否完整。"
            case .temporaryCopy: return "无法创建启动台数据库的临时副本，请检查可用磁盘空间。"
            }
        }
    }

    public static func systemURL() throws -> URL {
        let directory: URL
        var path = [CChar](repeating: 0, count: Int(PATH_MAX))
        let length = confstr(_CS_DARWIN_USER_DIR, &path, path.count)
        if length > 1, length <= path.count {
            directory = URL(fileURLWithPath: String(cString: path), isDirectory: true)
        } else {
            // Some restricted environments don't expose confstr. Darwin's
            // per-user temporary and cache directories are siblings T and 0.
            let temp = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            guard temp.path.hasPrefix("/private/var/folders/"), temp.lastPathComponent == "T" else {
                throw Failure.inaccessible
            }
            directory = temp.deletingLastPathComponent().appending(path: "0")
        }
        return directory.appending(path: "com.apple.dock.launchpad/db/db")
    }

    /// Compare file identity and nanosecond timestamps around both copies.
    /// Reading can update access times, so these are intentionally excluded.
    private static func stamp(_ url: URL) throws -> [Int64]? {
        var info = stat()
        guard lstat(url.path, &info) == 0 else {
            if errno == ENOENT { return nil }
            throw Failure.inaccessible
        }
        guard info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG) else { throw Failure.inaccessible }
        return [Int64(info.st_dev), Int64(bitPattern: info.st_ino), info.st_size,
                Int64(info.st_mtimespec.tv_sec), Int64(info.st_mtimespec.tv_nsec),
                Int64(info.st_ctimespec.tv_sec), Int64(info.st_ctimespec.tv_nsec)]
    }

    public static func read(at url: URL) throws -> Snapshot {
        guard url.isFileURL else { throw Failure.inaccessible }
        let fm = FileManager.default
        let files = [url, URL(fileURLWithPath: url.path + "-wal")]
        let before = try files.map(stamp)
        guard before[0] != nil else { throw Failure.missing }
        let dir = fm.temporaryDirectory.appending(path: "LaunchGrid-\(UUID().uuidString)")
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: false,
                                   attributes: [.posixPermissions: 0o700])
        } catch { throw Failure.temporaryCopy }
        defer { try? fm.removeItem(at: dir) }
        let copy = dir.appending(path: "db")
        for i in files.indices where before[i] != nil {
            let target = i == 0 ? copy : dir.appending(path: "db-wal")
            do { try fm.copyItem(at: files[i], to: target) }
            catch CocoaError.fileReadNoPermission { throw Failure.inaccessible }
            catch CocoaError.fileReadNoSuchFile { throw Failure.changing }
            catch { throw Failure.temporaryCopy }
            // Do not allow a symlink in the copy to point back to a live database.
            guard try stamp(target) != nil else { throw Failure.temporaryCopy }
        }
        guard try files.map(stamp) == before else { throw Failure.changing }
        return try query(copy)
    }

    private static func query(_ url: URL) throws -> Snapshot {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_PRIVATECACHE, nil) == SQLITE_OK,
              sqlite3_exec(db, "PRAGMA query_only=ON; PRAGMA trusted_schema=OFF;", nil, nil, nil) == SQLITE_OK
        else { throw Failure.incompatible }

        func scan(_ sql: String, row: (OpaquePointer) throws -> Void) throws {
            var statement: OpaquePointer?
            defer { sqlite3_finalize(statement) }
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
                throw Failure.incompatible
            }
            var status = sqlite3_step(statement)
            while status == SQLITE_ROW {
                try row(statement)
                status = sqlite3_step(statement)
            }
            guard status == SQLITE_DONE else { throw Failure.incompatible }
        }

        var root: Int64?
        try scan("SELECT value FROM dbinfo WHERE key = 'launchpad_root'") { stmt in
            guard root == nil, let raw = sqlite3_column_text(stmt, 0),
                  let id = Int64(String(cString: raw)), id > 0 else { throw Failure.incompatible }
            root = id
        }
        guard let root else { throw Failure.incompatible }
        var bookmarkColumn = "NULL"
        try scan("PRAGMA table_info(apps)") { stmt in
            if let name = sqlite3_column_text(stmt, 1), String(cString: name) == "bookmark" {
                bookmarkColumn = "a.bookmark"
            }
        }
        var rows: [Row] = []
        try scan("""
            SELECT i.rowid, i.parent_id, i.type, i.ordering, COALESCE(g.title, a.title), a.bundleid, \(bookmarkColumn)
            FROM items i
            LEFT JOIN groups g ON g.item_id = i.rowid
            LEFT JOIN apps a ON a.item_id = i.rowid
            ORDER BY i.parent_id, i.ordering, i.rowid
            """) { stmt in
            let bookmark = sqlite3_column_blob(stmt, 6).map {
                Data(bytes: $0, count: Int(sqlite3_column_bytes(stmt, 6)))
            }
            rows.append(Row(id: sqlite3_column_int64(stmt, 0),
                            parent: sqlite3_column_int64(stmt, 1),
                            type: Int(sqlite3_column_int64(stmt, 2)),
                            order: Int(sqlite3_column_int64(stmt, 3)),
                            title: sqlite3_column_text(stmt, 4).map { String(cString: $0) },
                            bundleID: sqlite3_column_text(stmt, 5).map { String(cString: $0) },
                            bookmark: bookmark))
        }
        guard rows.contains(where: { $0.id == root && $0.type == 1 }) else { throw Failure.incompatible }
        return Snapshot(root: root, rows: rows)
    }
}
