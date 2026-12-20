import AppKit
import Darwin

enum AppRemoval {
    private struct Target: Equatable {
        let url: URL
        let device: dev_t
        let inode: ino_t
    }

    static func isApplicationLocation(_ url: URL) -> Bool {
        guard url.isFileURL, (url.host ?? "").isEmpty,
              url.pathExtension.lowercased() == "app", !url.lastPathComponent.hasPrefix("."),
              !url.pathComponents.contains(".."), !url.pathComponents.contains(".") else { return false }
        let parent = url.deletingLastPathComponent().path
        return parent == "/Applications" ||
            parent == FileManager.default.homeDirectoryForCurrentUser.appending(path: "Applications").path
    }

    // A store receipt is an eligibility hint. Re-read the bundle identifier
    // from disk, since Bundle may cache metadata across app replacements.
    static func eligible(url: URL, id: String) -> Bool { target(url: url, id: id) != nil }

    private static func target(url: URL, id: String) -> Target? {
        guard isApplicationLocation(url), !id.isEmpty, !id.hasPrefix("path:"),
              id != Bundle.main.bundleIdentifier, !id.hasPrefix("com.apple.") else { return nil }
        let receipt = url.appending(path: "Contents/_MASReceipt/receipt")
        let info = url.appending(path: "Contents/Info.plist")
        var directory = stat(), file = stat()
        let protected = UInt32(UF_IMMUTABLE | SF_IMMUTABLE | SF_RESTRICTED | SF_NOUNLINK)
        guard lstat(url.path, &directory) == 0, directory.st_mode & mode_t(S_IFMT) == mode_t(S_IFDIR),
              directory.st_flags & protected == 0,
              lstat(receipt.path, &file) == 0, file.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              file.st_size > 0, receipt.resolvingSymlinksInPath().path == receipt.path,
              info.resolvingSymlinksInPath().path == info.path,
              (try? url.resourceValues(forKeys: [.volumeIsLocalKey]).volumeIsLocal) == true,
              FileManager.default.isDeletableFile(atPath: url.path),
              let data = try? Data(contentsOf: info),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              plist["CFBundleIdentifier"] as? String == id,
              plist["CFBundlePackageType"] as? String == "APPL" else { return nil }
        return Target(url: url, device: directory.st_dev, inode: directory.st_ino)
    }

    @MainActor
    static func request(_ app: InstalledApp, from window: NSWindow, completion: @escaping (Bool) -> Void) {
        func fail(_ message: String) {
            let alert = NSAlert()
            alert.messageText = "无法将“\(app.name)”移到废纸篓"
            alert.informativeText = message
            alert.addButton(withTitle: "好")
            alert.beginSheetModal(for: window) { _ in completion(false) }
        }
        guard let original = target(url: app.url, id: app.id) else {
            fail("应用已更改或受到保护。请重新扫描应用。")
            return
        }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "将“\(app.name)”移到废纸篓？"
        alert.informativeText = "这会从 Mac 上移除以下应用。清倒废纸篓之前，可在访达中将它放回原处。\n\n\(original.url.path)"
        alert.addButton(withTitle: "取消").keyEquivalent = "\r"
        let remove = alert.addButton(withTitle: "移到废纸篓")
        remove.hasDestructiveAction = true
        remove.keyEquivalent = ""
        alert.beginSheetModal(for: window) { response in
            guard response == .alertSecondButtonReturn else { completion(false); return }
            Task { @MainActor in
                guard NSRunningApplication.runningApplications(withBundleIdentifier: app.id).isEmpty else {
                    fail("请先退出“\(app.name)”，然后重试。")
                    return
                }
                guard target(url: app.url, id: app.id) == original else {
                    fail("确认期间应用已更改，操作已取消。请重新扫描应用。")
                    return
                }
                do {
                    let moved = try await NSWorkspace.shared.recycle([original.url])
                    guard moved[original.url] != nil else {
                        fail("访达未能移动这个应用，请检查访问权限。")
                        return
                    }
                    completion(true)
                } catch {
                    fail(error.localizedDescription)
                }
            }
        }
    }
}
