import AppKit
import LaunchCore

struct InstalledApp: Equatable {
    let id: String
    let name: String
    let url: URL
    let isUtility: Bool
    let canMoveToTrash: Bool
    fileprivate let terms: AppSearchTerms
    fileprivate let modified: Date?

    fileprivate init?(url: URL, imported: Bool = false) {
        guard let bundle = Bundle(url: url), let executable = bundle.executableURL else { return nil }
        let info = bundle.infoDictionary ?? [:]
        let filename = url.deletingPathExtension().lastPathComponent
        let id = bundle.bundleIdentifier ?? "path:" + url.standardizedFileURL.path
        guard id != "com.apple.apps.launcher", id != "com.apple.launchpad.launcher",
              !filename.lowercased().hasPrefix("uninstall "),
              !filename.lowercased().hasSuffix(" uninstaller") else { return nil }

        if imported {
            // An explicitly placed legacy icon can be a helper or menu bar app.
            guard FileManager.default.isExecutableFile(atPath: executable.path) else { return nil }
        } else {
            guard !filename.lowercased().hasSuffix(" helper"),
                  !filename.lowercased().hasSuffix("browserplugin") else { return nil }
            if info["LSBackgroundOnly"] as? Bool == true,
               info["LSApplicationCategoryType"] == nil { return nil }
        }

        let localized = bundle.localizedInfoDictionary ?? [:]
        let aliases = [localized["CFBundleDisplayName"], localized["CFBundleName"],
                       info["CFBundleDisplayName"], filename, info["CFBundleName"]]
            .compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        self.id = id
        name = aliases.first ?? filename
        self.url = url
        // Resolve the badge on the scanning queue, never during a page turn.
        canMoveToTrash = AppRemoval.eligible(url: url, id: id)
        isUtility = url.path.hasPrefix("/System/Applications/Utilities/")
        terms = AppSearchTerms(aliases)
        modified = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }
}

/// Public methods and the onChange callback run on the main thread. Only the
/// immutable catalog snapshot crosses queues, never AppKit images or views.
final class Catalog {
    private(set) var baseApps: [InstalledApp] = []
    private var supplemental: [InstalledApp] = []
    private(set) var apps: [InstalledApp] = []
    var onChange: (() -> Void)?
    private var byID: [String: InstalledApp] = [:]
    private var icons: [String: NSImage] = [:]
    private var scanning = false
    private var needsRefresh = false
    private var watchers: [URL: DispatchSourceFileSystemObject] = [:]
    private var pendingScan: DispatchWorkItem?

    private static let roots = [
        URL(fileURLWithPath: "/System/Applications", isDirectory: true),
        // /Applications/Safari.app can be a hidden symlink on newer systems.
        URL(fileURLWithPath: "/System/Cryptexes/App/System/Applications", isDirectory: true),
        URL(fileURLWithPath: "/Applications", isDirectory: true),
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true)
    ]

    deinit {
        pendingScan?.cancel()
        watchers.values.forEach { $0.cancel() }
    }

    func app(_ id: String) -> InstalledApp? { byID[id] }

    func icon(_ id: String) -> NSImage {
        if let cached = icons[id] { return cached }
        guard let app = byID[id] else { return NSWorkspace.shared.icon(for: .applicationBundle) }
        let icon = NSWorkspace.shared.icon(forFile: app.url.path)
        icon.size = NSSize(width: 128, height: 128)
        icons[id] = icon
        return icon
    }

    func search(_ text: String) -> [String] {
        apps.compactMap { app in app.terms.rank(for: text).map { ($0, app.id) } }
            .sorted { $0.0 < $1.0 }
            .map { $0.1 }
    }

    // Some applications have no CFBundleIdentifier. Dock used their filename
    // as the legacy ID, while LaunchGrid keeps a unique path-based ID.
    static func legacyID(for app: InstalledApp) -> String {
        app.id.hasPrefix("path:") ? app.url.deletingPathExtension().lastPathComponent : app.id
    }

    private static func localApp(at url: URL) -> InstalledApp? {
        guard url.isFileURL, (url.host ?? "").isEmpty || url.host == "localhost",
              url.pathExtension.lowercased() == "app",
              !url.path.hasPrefix("/net/"), !url.path.hasPrefix("/Network/"),
              !url.pathComponents.contains(".Trash"), !url.pathComponents.contains(".Trashes"),
              (try? url.resourceValues(forKeys: [.volumeIsLocalKey]).volumeIsLocal) == true
        else { return nil }
        return InstalledApp(url: url, imported: true)
    }

    /// Run during import preview only. Never open a bookmark, mount a volume,
    /// or accept a program merely because its display name happens to match.
    static func resolveLegacyApps(_ rows: [LegacyDatabase.Row], excluding: Set<String>) -> [InstalledApp] {
        var seen = excluding
        var resolved: [InstalledApp] = []
        for row in rows where row.type == 4 {
            guard let id = row.bundleID, !id.isEmpty, !seen.contains(id),
                  !(id == "com.apple.siri.launcher" && excluding.contains("com.apple.campo")),
                  id != "com.apple.apps.launcher", id != "com.apple.launchpad.launcher" else { continue }
            var match: InstalledApp?
            var stale = false
            if let bookmark = row.bookmark,
               let url = try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting],
                                  relativeTo: nil, bookmarkDataIsStale: &stale),
               let app = localApp(at: url), legacyID(for: app) == id {
                match = app
            }
            if match == nil {
                // Prefer the original build when several apps share one ID.
                let urls = NSWorkspace.shared.urlsForApplications(withBundleIdentifier: id)
                func rank(_ url: URL) -> (Int, Int, String) {
                    let name = url.deletingPathExtension().lastPathComponent
                    return (name == row.title ? 0 : 1, url.path.count, url.path)
                }
                for url in urls.sorted(by: { rank($0) < rank($1) }) {
                    if let app = localApp(at: url), app.id == id {
                        match = app
                        break
                    }
                }
            }
            if let app = match, !seen.contains(app.id) {
                seen.insert(id)
                seen.insert(app.id)
                resolved.append(app)
            }
        }
        return resolved
    }

    static func supplementalApps(paths: [String: String]) -> [InstalledApp] {
        paths.sorted { $0.key < $1.key }.compactMap { id, path in
            guard path.hasPrefix("/"),
                  let app = localApp(at: URL(fileURLWithPath: path, isDirectory: true)),
                  app.id == id else { return nil }
            return app
        }
    }

    /// The library coordinates the layout update and the single UI notification.
    func setSupplemental(_ extra: [InstalledApp]) {
        var ids = Set<String>()
        supplemental = extra.filter { ids.insert($0.id).inserted }.sorted { $0.id < $1.id }
        updateIndex()
    }

    private func updateIndex() {
        let baseIDs = Set(baseApps.map(\.id))
        let combined = baseApps + supplemental.filter { !baseIDs.contains($0.id) }
        watchDirectories(containing: combined)
        let next = Dictionary(uniqueKeysWithValues: combined.map { ($0.id, $0) })
        icons = icons.filter { byID[$0.key] == next[$0.key] }
        apps = combined
        byID = next
    }

    func refresh() {
        guard !scanning else { needsRefresh = true; return }
        scanning = true
        let previous = Dictionary(uniqueKeysWithValues: baseApps.map { ($0.url, $0) })
        let extras = supplemental
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let snapshot = Self.scan(previous: previous)
            let checked = Self.supplementalApps(paths: Dictionary(uniqueKeysWithValues: extras.map { ($0.id, $0.url.path) }))
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                let old = self.apps
                self.baseApps = snapshot
                // A restore or undo may have completed while the scan ran.
                if self.supplemental == extras { self.supplemental = checked }
                self.updateIndex()
                if old != self.apps { self.onChange?() }
                self.scanning = false
                if self.needsRefresh {
                    self.needsRefresh = false
                    self.refresh()
                }
            }
        }
    }

    private static func scan(previous: [URL: InstalledApp]) -> [InstalledApp] {
        var found = [String: InstalledApp]()
        for root in roots {
            guard let files = FileManager.default.enumerator(
                at: root, includingPropertiesForKeys: [.contentModificationDateKey],
                options: [.skipsHiddenFiles, .skipsPackageDescendants]
            ) else { continue }
            var paths: [URL] = []
            for case let url as URL in files where url.pathExtension.lowercased() == "app" {
                files.skipDescendants()
                paths.append(url)
            }
            // Prefer system locations, then the shortest path within each root,
            // independent of filesystem enumeration order.
            for url in paths.sorted(by: { ($0.path.count, $0.path) < ($1.path.count, $1.path) }) {
                let app: InstalledApp?
                if let old = previous[url], let modified = old.modified,
                   (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) == modified {
                    app = old
                } else {
                    app = InstalledApp(url: url)
                }
                if let app, found[app.id] == nil { found[app.id] = app }
            }
        }
        if found["com.apple.campo"] != nil { found["com.apple.siri.launcher"] = nil }
        return found.values.sorted { lhs, rhs in
            let a = order(lhs), b = order(rhs)
            if a != b { return a < b }
            let comparison = lhs.name.localizedStandardCompare(rhs.name)
            return comparison == .orderedSame ? lhs.id < rhs.id : comparison == .orderedAscending
        }
    }

    // Only the first-run layout uses this ordering. User edits live in Layout.
    private static let firstApps = [
        "Safari", "mail", "AddressBook", "iCal", "reminders", "Notes", "FaceTime",
        "MobileSMS", "Maps", "findmy", "PhotoBooth", "Photos", "Preview", "Music",
        "podcasts", "TV", "VoiceMemos", "iBooksX", "AppStore", "clock", "weather",
        "Home", "freeform", "calculator", "Passwords", "ScreenContinuity", "systempreferences"
    ].map { "com.apple." + $0 }

    private static func order(_ app: InstalledApp) -> Int {
        if let index = firstApps.firstIndex(of: app.id) { return index }
        if app.isUtility { return firstApps.count }
        if app.url.path.hasPrefix("/System/Applications/") { return firstApps.count + 1 }
        return firstApps.count + 2
    }

    // Watch the application directories themselves, not the contents of .app
    // packages. This avoids indexing every write an auto-updater makes.
    private func watchDirectories(containing snapshot: [InstalledApp]) {
        let directories = Set(Self.roots + snapshot.map { $0.url.deletingLastPathComponent() })
        for (url, watcher) in watchers where !directories.contains(url) {
            watcher.cancel()
            watchers[url] = nil
        }
        for url in directories where watchers[url] == nil {
            let fd = open(url.path, O_EVTONLY | O_CLOEXEC)
            guard fd >= 0 else { continue }
            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: .main
            )
            source.setCancelHandler { close(fd) }
            source.setEventHandler { [weak self] in
                guard let self else { return }
                if let watcher = self.watchers[url], !watcher.data.isDisjoint(with: [.delete, .rename]) {
                    watcher.cancel()
                    self.watchers[url] = nil
                }
                self.pendingScan?.cancel()
                let task = DispatchWorkItem { [weak self] in self?.refresh() }
                self.pendingScan = task
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: task)
            }
            watchers[url] = source
            source.resume()
        }
    }
}
