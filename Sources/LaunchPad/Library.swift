import Foundation
import LaunchCore

final class Library {
    let catalog = Catalog()
    private(set) var arrangement = Layout()
    private(set) var ready = false
    private var file: URL
    private var history: [Layout] = []
    var onChange: (() -> Void)?
    var onError: ((String) -> Void)?

    init(file: URL) {
        self.file = file
        if let data = try? Data(contentsOf: file),
           let paths = (try? JSONDecoder().decode(Layout.self, from: data))?.supplementalPaths {
            catalog.setSupplemental(Catalog.supplementalApps(paths: paths))
        }
        catalog.onChange = { [weak self] in self?.update() }
    }

    private func update() {
        let ids = catalog.apps.map(\.id)
        guard !ids.isEmpty else { return }
        var previous = arrangement
        if !ready {
            let exists = FileManager.default.fileExists(atPath: file.path)
            do {
                if exists {
                    previous = try JSONDecoder().decode(Layout.self, from: Data(contentsOf: file))
                    arrangement = previous
                    arrangement.reconcile(appIDs: ids)
                } else {
                    arrangement = Layout(appIDs: ids)
                }
            } catch {
                // Never overwrite an unreadable user layout.
                let backup = file.deletingLastPathComponent().appendingPathComponent("layout-\(UUID().uuidString).json")
                do {
                    try FileManager.default.moveItem(at: file, to: backup)
                    onError?("布局无法读取，原文件已保留在 \(backup.path)")
                } catch {
                    file = backup
                    onError?("原布局无法读取，新布局会保存到 \(backup.path)")
                }
                arrangement = Layout(appIDs: ids)
            }
            if !exists {
                arrangement.makeFolder(appIDs: catalog.apps.filter(\.isUtility).map(\.id), name: "实用工具")
            }
            ready = true
        } else {
            arrangement.reconcile(appIDs: ids)
            history.removeAll()
        }
        if arrangement != previous { save() }
        onChange?()
    }

    func change(_ block: (inout Layout) -> Void) {
        let old = arrangement
        block(&arrangement)
        if old != arrangement {
            history.append(old)
            if history.count > 30 { history.removeFirst() }
            save()
        }
    }

    func undo() {
        guard let old = history.popLast() else { return }
        if old.supplementalPaths != arrangement.supplementalPaths {
            catalog.setSupplemental(Catalog.supplementalApps(paths: old.supplementalPaths ?? [:]))
        }
        arrangement = old
        arrangement.reconcile(appIDs: catalog.apps.map(\.id))
        save()
        onChange?()
    }

    private var backupFile: URL {
        file.deletingLastPathComponent().appending(path: "layout-before-restore.json")
    }

    var hasBackup: Bool { FileManager.default.fileExists(atPath: backupFile.path) }

    enum RestoreError: LocalizedError {
        case outdated, identical, missingBackup
        var errorDescription: String? {
            switch self {
            case .outdated: return "应用列表发生了变化，请重新预览。当前布局未更改。"
            case .identical: return "当前布局和要恢复的布局相同，已保留原备份。"
            case .missingBackup: return "尚无可用的布局备份。"
            }
        }
    }

    func apply(_ plan: Restoration) throws {
        guard ready, plan.baseIDs == catalog.baseApps.map(\.id) else { throw RestoreError.outdated }
        try replace(with: plan.preview.layout, strict: true)
    }

    func restoreBackup() throws {
        guard ready, hasBackup else { throw RestoreError.missingBackup }
        let old = try JSONDecoder().decode(Layout.self, from: Data(contentsOf: backupFile))
        try replace(with: old, strict: false)
    }

    /// Back up before replacing. Both saves are atomic, and an error leaves
    /// the currently displayed grid and supplemental catalog untouched.
    private func replace(with layout: Layout, strict: Bool) throws {
        let extra = Catalog.supplementalApps(paths: layout.supplementalPaths ?? [:])
        var next = layout
        next.reconcile(appIDs: (catalog.baseApps + extra).map(\.id))
        if strict && next != layout { throw RestoreError.outdated }
        guard next != arrangement else { throw RestoreError.identical }
        try arrangement.save(to: backupFile)
        try next.save(to: file)
        history.append(arrangement)
        if history.count > 30 { history.removeFirst() }
        catalog.setSupplemental(extra)
        arrangement = next
        onChange?()
    }

    private func save() {
        do { try arrangement.save(to: file) }
        catch { onError?("无法保存启动台布局。\n" + error.localizedDescription) }
    }
}
