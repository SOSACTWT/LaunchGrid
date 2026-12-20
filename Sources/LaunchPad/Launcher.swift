import AppKit
import LaunchCore

final class Launcher: NSView, NSTextFieldDelegate {
    let library: Library
    var onDismiss: (() -> Void)?
    var onLaunch: ((InstalledApp) -> Void)?
    var onRestore: (() -> Void)?

    let wallpaper = Wallpaper()
    let search = SearchBox()
    let home = Board()
    let emptyMessage = NSTextField(labelWithString: "未找到应用")
    private let folderSurface = FolderSurface()
    private var folderOrigin = CGPoint.zero
    let panel = Canvas()
    let folderBoard = Board(style: .folder)
    let nameField = NSTextField()
    var folderID: String?
    var board: Board { folderID == nil ? home : folderBoard }
    var searching: Bool { !query.isEmpty }
    var query: String {
        let text = search.input.currentEditor()?.string ?? search.input.stringValue
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    var lastPage = 0
    var motion = PageMotion()
    var reduceSwipeMotion = false
    var pressed: (id: String, point: CGPoint)?
    var ghost: Tile?
    var edgeTimer: Timer?
    var edgeDirection = 0
    var holdTimer: Timer?
    var didHold = false
    var hoveredFolder: String?
    var hoverTimer: Timer?
    var editMode: EditMode = .off {
        didSet {
            home.editing = editMode != .off && folderID == nil
            folderBoard.editing = editMode != .off && folderID != nil
        }
    }
    var isRemoving = false
    var pendingRemoval: String?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    init(library: Library) {
        self.library = library
        super.init(frame: .zero)
        wantsLayer = true
        appearance = NSAppearance(named: .darkAqua)
        for view in [wallpaper, home, home.dots, search, emptyMessage, folderSurface] {
            addSubview(view)
        }
        folderSurface.wantsLayer = true
        for child in [panel, folderBoard, folderBoard.dots, nameField] { folderSurface.addSubview(child) }
        search.input.delegate = self
        search.onClear = { [weak self] in self?.clearSearch() }
        home.onPress = { [weak self] in self?.open($0) }
        folderBoard.onPress = home.onPress
        emptyMessage.textColor = .white.withAlphaComponent(0.9)
        emptyMessage.font = .systemFont(ofSize: 21, weight: .medium)
        emptyMessage.alignment = .center
        panel.wantsLayer = true
        panel.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.48).cgColor
        panel.layer?.cornerRadius = 38
        panel.layer?.cornerCurve = .continuous
        nameField.focusRingType = .none
        nameField.isBezeled = false
        nameField.drawsBackground = false
        nameField.font = .systemFont(ofSize: 27, weight: .light)
        nameField.alignment = .center
        nameField.textColor = .white
        nameField.cell?.isScrollable = true
        nameField.cell?.wraps = false
        nameField.delegate = self
        nameField.setAccessibilityLabel("文件夹名称")
        setFolderVisible(false)
    }
    required init?(coder: NSCoder) { fatalError() }

    func prepare(for screen: NSScreen) {
        wallpaper.frame = bounds
        wallpaper.update(for: screen)
        let visible = screen.visibleFrame
        let top = max(screen.frame.maxY - visible.maxY, screen.safeAreaInsets.top)
        let bottom = max(40, visible.minY - screen.frame.minY)
        let left = visible.minX - screen.frame.minX
        let center = left + visible.width / 2
        let space = bounds.height - top - bottom
        let margin = min(25, max(10, round(space * 0.031)))
        let gridY = top + margin + 35
        let gridHeight = max(150, space - margin - 35 - min(75, space * 0.085))
        home.frame = CGRect(x: left, y: gridY, width: visible.width, height: gridHeight)
        let area = home.grid.area.offsetBy(dx: left, dy: gridY)
        let searchWidth = min(320, max(250, round(visible.width / 6)))
        search.frame = CGRect(x: round(center - searchWidth / 2), y: round(area.minY - 35), width: searchWidth, height: 25)
        search.refresh(focused: search.input.currentEditor() != nil)
        home.dots.frame = CGRect(x: left, y: round(area.maxY + margin - 14), width: visible.width, height: 28)
        emptyMessage.frame = CGRect(x: left, y: home.frame.midY - 15, width: visible.width, height: 30)
        folderSurface.frame = bounds
        let inset = min(32, max(12, (space - area.height - 60) / 2))
        let panelY = round(top + (space - area.height - inset * 2) / 2 + min(34, inset))
        panel.frame = CGRect(x: area.minX - 20, y: panelY, width: area.width + 40, height: area.height + inset * 2)
        nameField.frame = CGRect(x: center - area.width * 0.38, y: panelY - 51, width: area.width * 0.76, height: 40)
        folderBoard.frame = CGRect(x: area.minX, y: panelY + inset, width: area.width, height: area.height)
        folderBoard.dots.frame = CGRect(x: area.minX, y: panel.frame.maxY - inset / 2 - 13, width: area.width, height: 26)
        reload()
    }

    func reload() {
        cancelDrag()
        if !searching { lastPage = min(lastPage, library.arrangement.pages.count - 1) }
        refreshHome()
        if let id = folderID {
            if library.arrangement.folders[id] != nil {
                refreshFolder(page: folderBoard.page)
            } else { closeFolder() }
        }
    }

    private func sliced(_ ids: [String], capacity: Int) -> [[String]] {
        stride(from: 0, to: ids.count, by: capacity).map { Array(ids[$0...].prefix(capacity)) }
    }

    func refreshHome(extraPage: Bool = false) {
        if folderID == nil { motion = PageMotion() }
        var pages = library.arrangement.pages
        if searching { pages = sliced(library.catalog.search(query), capacity: home.grid.capacity) }
        if extraPage { pages.append([]) }
        home.reset(pages: pages, page: searching ? 0 : lastPage, folders: library.arrangement.folders, catalog: library.catalog)
        if searching && !home.items.isEmpty { home.selection = 0 }
        emptyMessage.isHidden = !pages.isEmpty
    }

    func refreshFolder(page: Int = 0) {
        guard let id = folderID, let folder = library.arrangement.folders[id] else { return }
        motion = PageMotion()
        folderBoard.reset(folder: folder, page: page, catalog: library.catalog)
        if nameField.currentEditor() == nil { nameField.stringValue = folder.name }
    }

    func open(_ id: String) {
        if library.arrangement.folders[id] != nil {
            window?.makeFirstResponder(self)
            if let i = home.items.firstIndex(of: id) {
                let icon = home.grid.icon(i)
                folderOrigin = home.convert(CGPoint(x: icon.midX, y: icon.midY), to: self)
            } else { folderOrigin = CGPoint(x: bounds.midX, y: bounds.midY) }
            folderID = id
            refreshFolder()
            setFolderVisible(true, animated: true)
        } else if let app = library.catalog.app(id) {
            onLaunch?(app)
        }
    }

    private func setFolderVisible(_ visible: Bool, animated: Bool = false) {
        home.stopSliding()
        folderBoard.stopSliding()
        let duration = animated ? (visible ? 0.21 : 0.16) : 0
        folderSurface.layer?.removeAnimation(forKey: "opening")
        if visible { folderSurface.isHidden = false }
        if animated {
            folderSurface.zoomIn(from: 0.46, around: folderOrigin, closing: !visible, duration: duration)
        }
        folderSurface.animate(duration, changes: { $0.alphaValue = visible ? 1 : 0 }) { [weak self] in
            guard self?.folderID == nil else { return }
            self?.folderSurface.isHidden = true
        }
        nameField.isEditable = visible
        home.covered = visible
        home.animate(duration * 0.8) { $0.alphaValue = visible ? 0 : 1 }
        home.editing = !visible && editMode != .off
        folderBoard.editing = visible && editMode != .off
        home.dots.isHidden = visible
        search.isHidden = visible
        motion = PageMotion()
    }

    func closeFolder(animated: Bool = true) {
        window?.makeFirstResponder(self)
        let transition = animated && folderID != nil && ghost == nil
        folderID = nil
        setFolderVisible(false, animated: transition)
    }

    func reset() {
        cancelDrag()
        editMode = .off
        closeFolder(animated: false)
        if !search.input.stringValue.isEmpty { clearSearch() }
        home.selection = nil
    }

    func clearSearch() {
        window?.makeFirstResponder(self)
        search.input.stringValue = ""
        search.refresh(focused: false)
        refreshHome()
    }

    func controlTextDidBeginEditing(_ obj: Notification) {
        if obj.object as? NSTextField === search.input { search.refresh(focused: true) }
    }

    func controlTextDidChange(_ obj: Notification) {
        if obj.object as? NSTextField === search.input {
            search.refresh(focused: true)
            refreshHome()
        }
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        if obj.object as? NSTextField === nameField, let id = folderID {
            library.change { $0.rename(id, to: nameField.stringValue) }
            nameField.stringValue = library.arrangement.folders[id]?.name ?? ""
            refreshHome()
        } else {
            search.refresh(focused: false)
        }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        // Let the input method handle candidate selection, confirmation and cancellation.
        guard !textView.hasMarkedText() else { return false }
        switch commandSelector {
        case #selector(NSResponder.insertNewline(_:)):
            if control === search.input, let event = window?.currentEvent, event.type == .keyDown,
               event.modifierFlags.contains(.command) { return true }
            if control === nameField { window?.makeFirstResponder(self) }
            else if searching || board.selection != nil { openSelection() }
        case #selector(NSResponder.cancelOperation(_:)):
            if control === nameField {
                let original = folderID.flatMap { library.arrangement.folders[$0]?.name } ?? ""
                textView.string = original
                nameField.stringValue = original
                window?.makeFirstResponder(self)
            } else if textView.string.isEmpty {
                window?.makeFirstResponder(self)
                escape()
            } else { clearSearch() }
        default:
            guard control === search.input else { return false }
            if let event = window?.currentEvent, event.type == .keyDown,
               !event.modifierFlags.intersection([.control, .option, .command]).isEmpty { return false }
            let step: Int
            switch commandSelector {
            case #selector(NSResponder.moveLeft(_:)), #selector(NSResponder.insertBacktab(_:)): step = -1
            case #selector(NSResponder.moveRight(_:)), #selector(NSResponder.insertTab(_:)): step = 1
            case #selector(NSResponder.moveUp(_:)): step = -board.grid.columns
            case #selector(NSResponder.moveDown(_:)): step = board.grid.columns
            default: return false
            }
            if textView.string.isEmpty { window?.makeFirstResponder(self) }
            moveSelection(step)
        }
        return true
    }
}
