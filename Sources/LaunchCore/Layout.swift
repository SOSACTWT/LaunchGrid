import Foundation

public struct Folder: Codable, Equatable, Sendable {
    public fileprivate(set) var name: String
    public private(set) var appIDs: [String]

    // Earlier layouts store only appIDs. Preserve explicit breaks from
    // Launchpad even if a page holds fewer than 35 apps.
    private var legacyPageSizes: [Int]?
    public var pageCapacity: Int { Layout.pageSize }

    public fileprivate(set) var pages: [[String]] {
        get {
            var sizes = (legacyPageSizes ?? []).makeIterator()
            var remaining = appIDs[...]
            var result = [[String]]()
            while !remaining.isEmpty {
                let size = min(pageCapacity, max(1, sizes.next() ?? pageCapacity))
                result.append(Array(remaining.prefix(size)))
                remaining = remaining.dropFirst(size)
            }
            return result
        }
        set {
            appIDs = newValue.flatMap { $0 }
            if legacyPageSizes != nil {
                legacyPageSizes = newValue.map(\.count).filter { $0 > 0 }
            }
        }
    }

    init(name: String, appIDs: [String]) {
        self.name = name
        self.appIDs = appIDs
    }

    init(name: String, legacyPages: [[String]]) {
        self.name = name
        self.appIDs = legacyPages.flatMap { $0 }
        self.legacyPageSizes = legacyPages.flatMap(Layout.paginate).map(\.count)
    }
}

/// Each installed app occupies one slot, either on a page or in a top-level folder.
public struct Layout: Codable, Equatable, Sendable {
    public static let pageSize = 35
    public private(set) var pages: [[String]] = [[]]
    public private(set) var folders: [String: Folder] = [:]
    /// Only apps outside the normal scan that were verified during a restore.
    /// Optional so layouts saved by the first release decode unchanged.
    public private(set) var supplementalPaths: [String: String]?

    public init(appIDs: [String] = []) {
        reconcile(appIDs: appIDs)
    }

    init(importedPages: [[String]], folders: [String: Folder], installed: [String], paths: [String: String]) {
        pages = importedPages
        self.folders = folders
        supplementalPaths = paths.isEmpty ? nil : paths
        reconcile(appIDs: installed)
    }

    /// Keep the user's page breaks. Newly installed apps go at the end, in discovery order.
    public mutating func reconcile(appIDs: [String]) {
        let installed = Set(appIDs.filter { !$0.isEmpty })
        if let paths = supplementalPaths {
            let kept = paths.filter { installed.contains($0.key) }
            supplementalPaths = kept.isEmpty ? nil : kept
        }
        var remaining = installed
        var keptFolders = [String: Folder]()
        var keptPages = [[String]]()
        for page in pages {
            var items = [String]()
            for id in page {
                if var folder = folders[id], !installed.contains(id) {
                    folder.pages = folder.pages.map { $0.filter { remaining.remove($0) != nil } }
                    if folder.appIDs.count >= 2 {
                        keptFolders[id] = folder
                        items.append(id)
                    } else if let lastApp = folder.appIDs.first {
                        items.append(lastApp)
                    }
                } else if remaining.remove(id) != nil {
                    items.append(id)
                }
            }
            keptPages += Self.paginate(items)
        }
        let lastPage = keptPages.popLast() ?? []
        keptPages += Self.paginate(lastPage + appIDs.filter { remaining.remove($0) != nil })
        pages = keptPages.isEmpty ? [[]] : keptPages
        folders = keptFolders
    }

    /// Use the page number before removal and the slot after removal. Dragging to
    /// pages.count creates a page. Overflow advances one icon per full page.
    @discardableResult
    public mutating func move(_ id: String, toPage page: Int, index: Int) -> Bool {
        guard (0...pages.count).contains(page), detach(id) else { return false }
        Self.insert(id, into: &pages, page: page, index: index, capacity: Self.pageSize)
        return true
    }

    private static func insert(_ id: String, into pages: inout [[String]], page: Int, index: Int, capacity: Int) {
        var destination = page
        var slot = min(max(0, index), capacity - 1)
        var item = id
        while true {
            if destination == pages.count { pages.append([]) }
            pages[destination].insert(item, at: min(slot, pages[destination].count))
            guard pages[destination].count > capacity else { break }
            item = pages[destination].removeLast()
            destination += 1
            slot = 0
        }
        pages.removeAll(where: \.isEmpty)
    }

    /// Drop onto an app to form a folder, or onto an existing folder to append.
    @discardableResult
    public mutating func group(_ appID: String, onto targetID: String, name: String = "文件夹") -> String? {
        guard appID != targetID, folders[appID] == nil else { return nil }
        if let target = folders[targetID] {
            if target.appIDs.contains(appID) { return targetID }
            return move(appID, into: targetID, index: target.appIDs.count) ? targetID : nil
        }
        guard location(of: targetID) != nil, detach(appID),
              let slot = location(of: targetID) else { return nil }
        let id = createFolder([targetID, appID], name: name)
        pages[slot.page][slot.index] = id
        pages.removeAll(where: \.isEmpty)
        return id
    }

    /// For initial setup only. Unlike a drag, grouping here also repacks all pages.
    @discardableResult
    public mutating func makeFolder(appIDs: [String], name: String) -> String? {
        let members = Set(appIDs)
        let icons = pages.flatMap { $0 }
        guard members.count >= 2, members.count == appIDs.count,
              members.isDisjoint(with: folders.keys), members.isSubset(of: icons),
              let anchor = icons.first(where: members.contains) else { return nil }
        let id = createFolder(appIDs, name: name)
        pages = Self.paginate(icons.compactMap { icon in
            if icon == anchor { return id }
            return members.contains(icon) ? nil : icon
        })
        return id
    }

    @discardableResult
    public mutating func move(_ appID: String, into folderID: String, index: Int) -> Bool {
        guard let folder = folders[folderID] else { return false }
        var slot = max(0, index)
        // A flat position can refer to either side of a page break.
        if folder.appIDs.firstIndex(of: appID) == slot { return true }
        let members = folder.pages
        for (page, items) in members.enumerated() {
            let count = items.count - (items.contains(appID) ? 1 : 0)
            if slot < count || (page == members.count - 1 && count < folder.pageCapacity) {
                return move(appID, into: folderID, toPage: page, index: slot)
            }
            slot -= count
        }
        return move(appID, into: folderID, toPage: members.count, index: 0)
    }

    /// Resolve the destination before discarding any newly empty source page.
    @discardableResult
    public mutating func move(_ appID: String, into folderID: String, toPage page: Int, index: Int) -> Bool {
        guard folders[appID] == nil, var folder = folders[folderID] else { return false }
        var members = folder.pages
        guard (0...members.count).contains(page) else { return false }
        if let source = members.firstIndex(where: { $0.contains(appID) }) {
            // Keep a two-app folder intact when reordering its contents.
            members[source].removeAll { $0 == appID }
        } else if !detach(appID) {
            return false
        }
        Self.insert(appID, into: &members, page: page, index: index, capacity: folder.pageCapacity)
        folder.pages = members
        folders[folderID] = folder
        pages.removeAll(where: \.isEmpty)
        return true
    }

    @discardableResult
    public mutating func rename(_ folderID: String, to name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, folders[folderID] != nil else { return false }
        folders[folderID]?.name = trimmed
        return true
    }

    public static func load(from url: URL, appIDs: [String]) throws -> Layout {
        do {
            let data = try Data(contentsOf: url)
            var layout = try JSONDecoder().decode(Layout.self, from: data)
            layout.reconcile(appIDs: appIDs)
            return layout
        } catch CocoaError.fileReadNoSuchFile {
            return Layout(appIDs: appIDs)
        }
    }

    public func save(to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: url, options: .atomic)
    }

    fileprivate static func paginate(_ items: [String]) -> [[String]] {
        stride(from: 0, to: items.count, by: pageSize).map { Array(items[$0...].prefix(pageSize)) }
    }

    private mutating func createFolder(_ members: [String], name: String) -> String {
        let id = "folder:" + UUID().uuidString
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        folders[id] = Folder(name: trimmed.isEmpty ? "文件夹" : trimmed, appIDs: members)
        return id
    }

    private func location(of id: String) -> (page: Int, index: Int)? {
        for page in pages.indices {
            if let index = pages[page].firstIndex(of: id) { return (page, index) }
        }
        return nil
    }

    /// Delay pruning empty pages until the destination has been resolved.
    private mutating func detach(_ id: String) -> Bool {
        if let slot = location(of: id) {
            pages[slot.page].remove(at: slot.index)
            return true
        }
        guard let (parentID, parent) = folders.first(where: { $0.value.appIDs.contains(id) }),
              let slot = location(of: parentID) else { return false }
        if parent.appIDs.count == 2, let other = parent.appIDs.first(where: { $0 != id }) {
            pages[slot.page][slot.index] = other
            folders.removeValue(forKey: parentID)
        } else {
            folders[parentID]?.pages = parent.pages.map { $0.filter { $0 != id } }
        }
        return true
    }
}
