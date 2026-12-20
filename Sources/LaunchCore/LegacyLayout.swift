import Foundation

/// Read only entries reachable from launchpad_root. macOS also has a
/// launchpad_version_root containing duplicates and auxiliary app versions.
public struct LegacyLayout: Sendable {
    private struct Slot: Sendable {
        let folder: LegacyDatabase.Row?
        let memberPages: [[LegacyDatabase.Row]]
    }

    public struct Preview: Sendable {
        public let layout: Layout
        public let matched: Int
        public let skipped: [String]
        public let added: [String]
        public let originalPages: Int
    }

    public enum Failure: LocalizedError {
        case empty, noMatches
        public var errorDescription: String? {
            switch self {
            case .empty: return "旧版启动台中没有可恢复的页面。当前布局未更改。"
            case .noMatches: return "没有找到与旧布局匹配的已安装应用。当前布局未更改。"
            }
        }
    }

    private let pages: [[Slot]]
    public var applications: [LegacyDatabase.Row] { pages.joined().flatMap { $0.memberPages.joined() } }

    public init(_ snapshot: LegacyDatabase.Snapshot) throws {
        let children = Dictionary(grouping: snapshot.rows, by: \.parent)
        func ordered(_ parent: Int64) -> [LegacyDatabase.Row] {
            (children[parent] ?? []).sorted { ($0.order, $0.id) < ($1.order, $1.id) }
        }
        func folderPages(_ id: Int64) -> [[LegacyDatabase.Row]] {
            var pages = [[LegacyDatabase.Row]]()
            // Some databases also have apps directly under the folder.
            var direct = [LegacyDatabase.Row]()
            for child in ordered(id) {
                if child.type == 4 { direct.append(child) }
                guard child.type == 3 else { continue }
                if !direct.isEmpty { pages.append(direct); direct = [] }
                let page = ordered(child.id).filter { $0.type == 4 }
                if !page.isEmpty { pages.append(page) }
            }
            if !direct.isEmpty { pages.append(direct) }
            return pages
        }
        var result = [[Slot]]()
        for page in ordered(snapshot.root) where page.type == 3 {
            var items = [Slot]()
            for row in ordered(page.id) {
                switch row.type {
                case 4: items.append(Slot(folder: nil, memberPages: [[row]]))
                case 2:
                    let members = folderPages(row.id)
                    if !members.isEmpty { items.append(Slot(folder: row, memberPages: members)) }
                default: continue
                }
            }
            if !items.isEmpty { result.append(items) }
        }
        guard !result.isEmpty else { throw Failure.empty }
        pages = result
    }

    public func preview(installed: [String], aliases: [String: String] = [:],
                        paths: [String: String] = [:]) throws -> Preview {
        let available = Set(installed)
        let direct = Set(applications.compactMap(\.bundleID)).intersection(available)
        var used = Set<String>()
        var skipped = [String]()
        var folders = [String: Folder]()
        var grid = [[String]]()
        func match(_ app: LegacyDatabase.Row) -> String? {
            let old = app.bundleID ?? ""
            let id = available.contains(old) ? old : aliases[old] ?? ""
            guard !id.isEmpty, available.contains(id), old == id || !direct.contains(id) else {
                skipped.append(app.title ?? (old.isEmpty ? "未知应用" : old))
                return nil
            }
            return used.insert(id).inserted ? id : nil
        }
        for page in pages {
            var icons = [String]()
            for slot in page {
                let members = slot.memberPages.map { $0.compactMap(match) }
                if let folder = slot.folder, members.joined().count >= 2 {
                    let id = "folder:launchpad-\(folder.id)"
                    let name = folder.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    folders[id] = Folder(name: name.isEmpty ? "文件夹" : name, legacyPages: members)
                    icons.append(id)
                } else {
                    icons.append(contentsOf: members.joined())
                }
            }
            if !icons.isEmpty { grid.append(icons) }
        }
        guard !used.isEmpty else { throw Failure.noMatches }
        // Additional apps get their own page, keeping the last original page intact.
        let added = installed.filter { !used.contains($0) }
        if !added.isEmpty { grid.append(added) }
        let layout = Layout(importedPages: grid, folders: folders, installed: installed, paths: paths)
        return Preview(layout: layout, matched: used.count, skipped: skipped, added: added, originalPages: pages.count)
    }
}
