import Foundation
import LaunchCore

/// An immutable preview. Constructing it does not change the catalog or any layout.
struct Restoration {
    let preview: LegacyLayout.Preview
    let baseIDs: [String]
    let names: [String: String]

    static func fromSystem(base: [InstalledApp]) throws -> Restoration {
        let source = try LegacyDatabase.read(at: LegacyDatabase.systemURL())
        return try Restoration(source: source, base: base)
    }

    init(source: LegacyDatabase.Snapshot, base: [InstalledApp]) throws {
        let old = try LegacyLayout(source)
        baseIDs = base.map(\.id)
        let extra = Catalog.resolveLegacyApps(old.applications, excluding: Set(baseIDs))
        let apps = base + extra
        names = Dictionary(uniqueKeysWithValues: apps.map { ($0.id, $0.name) })
        var aliases = [
            "com.apple.siri.launcher": "com.apple.campo",
            "com.figma.Desktop.dua": "com.figma.Desktop"
        ]
        for app in apps where app.id.hasPrefix("path:") {
            aliases[Catalog.legacyID(for: app)] = app.id
        }
        let paths = Dictionary(uniqueKeysWithValues: extra.map { ($0.id, $0.url.path) })
        preview = try old.preview(installed: apps.map(\.id), aliases: aliases, paths: paths)
    }

    var summary: String {
        let count = preview.layout.folders.count
        return "已匹配 \(preview.matched) 个应用。"
            + (count == 0 ? "" : "将按原分页和顺序恢复 \(count) 个文件夹。")
            + (preview.added.isEmpty ? "" : "另有 \(preview.added.count) 个应用会放到新页面。")
            + (preview.skipped.isEmpty ? "" : "有 \(preview.skipped.count) 条旧记录未匹配，将跳过。")
    }

}
