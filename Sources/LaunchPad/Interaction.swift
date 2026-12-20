import AppKit
import LaunchCore

extension Launcher {
    enum EditMode { case off, option, held }

    override func flagsChanged(with event: NSEvent) {
        if event.modifierFlags.contains(.option) {
            guard event.keyCode == 58 || event.keyCode == 61,
                  event.modifierFlags.intersection([.command, .control]).isEmpty,
                  search.input.currentEditor() == nil, nameField.currentEditor() == nil,
                  editMode == .off, !isRemoving else { return }
            editMode = .option
            if pressed != nil { didHold = true }
        } else if editMode == .option {
            editMode = .off
        }
    }

    private func armLongPress(for id: String) {
        guard editMode == .off else { return }
        let timer = Timer(timeInterval: 0.55, repeats: false) { [weak self] _ in
            guard let self, self.pressed?.id == id, self.ghost == nil else { return }
            self.didHold = true
            self.board.selection = nil
            self.editMode = .held
        }
        holdTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func requestRemoval(_ id: String) {
        guard !isRemoving, let window, let app = library.catalog.app(id) else { return }
        isRemoving = true
        editMode = .off
        AppRemoval.request(app, from: window) { [weak self] removed in
            guard let self else { return }
            self.isRemoving = false
            if removed { self.library.catalog.refresh() }
            self.window?.makeFirstResponder(self)
        }
    }

    func turn(to index: Int, velocity: CGFloat = 0) {
        board.turn(to: index, animated: true, velocity: velocity)
        if folderID == nil && !searching { lastPage = home.page }
    }

    override func scrollWheel(with event: NSEvent) {
        guard ghost == nil, event.momentumPhase.isEmpty else { return }
        handleScroll(dx: event.scrollingDeltaX, dy: event.scrollingDeltaY, phase: event.phase,
                     precise: event.hasPreciseScrollingDeltas, time: event.timestamp)
    }

    func handleScroll(dx: CGFloat, dy: CGFloat, phase: NSEvent.Phase, precise: Bool, time: TimeInterval) {
        if !precise || phase.isEmpty {
            let step = motion.wheel(delta: abs(dx) > abs(dy) ? dx : dy, time: time)
            if step != 0 { turn(to: board.page + step) }
            return
        }
        guard !phase.contains(.mayBegin) else { return }
        if phase.contains(.began) || !motion.isTracking {
            reduceSwipeMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        }
        let offset = motion.track(delta: dx, vertical: dy, time: time, began: phase.contains(.began))
        if phase.contains(.ended) || phase.contains(.cancelled) {
            let active = motion.isTracking
            let velocity = motion.velocity
            let cancelled = phase.contains(.cancelled)
            let step = motion.finish(width: board.bounds.width, cancelled: cancelled)
            if active { turn(to: board.page + step, velocity: cancelled ? 0 : velocity) }
        } else if motion.isTracking && !reduceSwipeMotion {
            board.slide(by: offset)
        }
    }

    override func swipe(with event: NSEvent) {
        guard ghost == nil, event.deltaX != 0 else { return }
        turn(to: board.page + (event.deltaX < 0 ? 1 : -1))
    }

    func openSelection() {
        let i = board.selection ?? 0
        guard board.items.indices.contains(i) else { return }
        let id = board.items[i]
        if editMode == .off || library.arrangement.folders[id] != nil { open(id) }
    }

    func moveSelection(_ step: Int) {
        guard !board.items.isEmpty else { return }
        guard let i = board.selection else { board.selection = 0; return }
        let next = i + step
        if next >= board.items.count && board.page + 1 < board.pages.count {
            turn(to: board.page + 1)
            board.selection = 0
        } else if next < 0 && board.page > 0 {
            turn(to: board.page - 1)
            board.selection = board.items.count - 1
        } else {
            board.selection = min(board.items.count - 1, max(0, next))
        }
    }

    func escape() {
        if ghost != nil { cancelDrag(); reload() }
        else if editMode != .off { cancelDrag(); editMode = .off }
        else if folderID != nil { closeFolder() }
        else if search.input.currentEditor() != nil || !search.input.stringValue.isEmpty { clearSearch() }
        else { onDismiss?() }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.modifierFlags.contains(.command) else { return super.performKeyEquivalent(with: event) }
        switch event.keyCode {
        case 123, 124:
            guard ghost == nil, nameField.currentEditor() == nil,
                  (search.input.currentEditor() as? NSTextView)?.hasMarkedText() != true else { return false }
            turn(to: board.page + (event.keyCode == 123 ? -1 : 1))
        case 12: NSApp.terminate(nil)
        case 13: onDismiss?()
        case 15 where event.modifierFlags.contains(.shift) && ghost == nil: onRestore?()
        case 6 where window?.firstResponder === self: library.undo()
        default:
            if let editor = window?.firstResponder as? NSTextView {
                switch event.charactersIgnoringModifiers?.lowercased() {
                case "c": editor.copy(nil)
                case "v": editor.paste(nil)
                case "a": editor.selectAll(nil)
                case "x": editor.cut(nil)
                case "z": editor.undoManager?.undo()
                default: return super.performKeyEquivalent(with: event)
                }
            } else { return super.performKeyEquivalent(with: event) }
        }
        return true
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { escape(); return }
        guard ghost == nil else { return }
        switch event.keyCode {
        case 36, 76:
            if !event.modifierFlags.contains(.command) { openSelection() }
        case 123: moveSelection(-1)
        case 124: moveSelection(1)
        case 125: moveSelection(board.grid.columns)
        case 126: moveSelection(-board.grid.columns)
        case 121: turn(to: board.page + 1)
        case 116: turn(to: board.page - 1)
        case 48: moveSelection(event.modifierFlags.contains(.shift) ? -1 : 1)
        default:
            guard folderID == nil, !event.modifierFlags.contains(.command),
                  let text = event.characters, !text.isEmpty,
                  text.rangeOfCharacter(from: .controlCharacters) == nil else { return }
            editMode = .off
            window?.makeFirstResponder(search.input)
            search.refresh(focused: true)
            search.input.currentEditor()?.keyDown(with: event)
        }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        guard !isRemoving else { return }
        let point = convert(event.locationInWindow, from: nil)
        window?.makeFirstResponder(self)
        cancelDrag()
        if let i = board.dots.index(at: board.dots.convert(point, from: self)) {
            turn(to: i)
        } else if abs(board.visibleOffset) > 6 {
            // A click while the previous page is visible must not launch a
            // different app at the same grid position on the incoming page.
            return
        } else if let id = board.removalTarget(at: board.convert(point, from: self)) {
            pendingRemoval = id
        } else if let id = board.hit(board.convert(point, from: self)) {
            pressed = (id, point)
            didHold = editMode == .option
            if editMode == .off { board.selection = board.items.firstIndex(of: id) }
            armLongPress(for: id)
        } else if editMode != .off {
            editMode = .off
        } else if folderID != nil {
            if !panel.frame.contains(point) { closeFolder() }
        } else { onDismiss?() }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let pressed else { return }
        let pt = convert(event.locationInWindow, from: nil)
        if ghost == nil {
            guard hypot(pt.x - pressed.point.x, pt.y - pressed.point.y) > 5 else { return }
            holdTimer?.invalidate()
            if searching { clearSearch() }
            let d = board.grid.iconSize * 1.08
            let tile = Tile(id: pressed.id, folder: library.arrangement.folders[pressed.id], catalog: library.catalog,
                            diameter: d)
            tile.frame = CGRect(x: 0, y: 0, width: board.grid.cellWidth, height: d + 35)
            tile.alphaValue = 0.87
            addSubview(tile)
            ghost = tile
            board.selection = nil
        }
        if handOffToDockIfNeeded(event, id: pressed.id, point: pt) { return }
        moveDrag(to: pt)
    }

    private func destination(at point: CGPoint, source: String) -> Grid.Drop {
        board.grid.drop(at: board.convert(point, from: self), count: board.items.count,
                        source: board.items.firstIndex(of: source),
                        canGroup: folderID == nil && library.arrangement.folders[source] == nil)
    }

    private func moveDrag(to point: CGPoint) {
        guard let ghost else { return }
        ghost.setFrameOrigin(CGPoint(x: point.x - ghost.frame.width / 2, y: point.y - ghost.frame.height / 2 + 10))
        if folderID != nil && !panel.frame.insetBy(dx: -10, dy: -10).contains(point) {
            closeFolder()
        }
        let drop = destination(at: point, source: ghost.id)
        board.markDrop(drop, source: ghost.id)
        if case .group(let i) = drop, library.arrangement.folders[board.items[i]] != nil {
            hover(over: board.items[i])
        } else { hover(over: nil) }
        let edge = folderID == nil ? homePagingFrame : panel.frame
        let direction = point.x < edge.minX + 35 ? -1 : point.x > edge.maxX - 35 ? 1 : 0
        if direction != edgeDirection {
            edgeDirection = direction
            edgeTimer?.invalidate()
            guard direction != 0 else { return }
            let timer = Timer(timeInterval: 0.58, repeats: true) { [weak self] _ in
                self?.turnDuringDrag()
            }
            RunLoop.main.add(timer, forMode: .common)
            edgeTimer = timer
        }
    }

    /// Spring open a folder so a dragged app can be placed in a specific
    /// slot. A quick drop still appends, and hovering never edits the model.
    private func hover(over folder: String?) {
        guard folder != hoveredFolder else { return }
        hoveredFolder = folder
        hoverTimer?.invalidate()
        hoverTimer = nil
        guard let folder else { return }
        let timer = Timer(timeInterval: 0.65, repeats: false) { [weak self] _ in
            guard let self, let ghost = self.ghost, self.hoveredFolder == folder,
                  self.home.items.contains(folder), self.library.arrangement.folders[folder] != nil else { return }
            self.hover(over: nil)
            self.home.markDrop(nil, source: nil)
            self.open(folder)
            self.moveDrag(to: CGPoint(x: ghost.frame.midX, y: ghost.frame.midY - 10))
        }
        hoverTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func turnDuringDrag() {
        guard let ghost, edgeDirection != 0 else { return }
        let next = board.page + edgeDirection
        if folderID == nil && next == library.arrangement.pages.count && home.pages.count == next {
            refreshHome(extraPage: true)
        }
        guard board.pages.indices.contains(next) else { return }
        turn(to: next)
        let point = CGPoint(x: ghost.frame.midX, y: ghost.frame.midY - 10)
        board.markDrop(destination(at: point, source: ghost.id), source: ghost.id)
    }

    override func mouseUp(with event: NSEvent) {
        holdTimer?.invalidate()
        holdTimer = nil
        let point = convert(event.locationInWindow, from: nil)
        if let pendingRemoval {
            self.pendingRemoval = nil
            if board.removalTarget(at: board.convert(point, from: self)) == pendingRemoval {
                requestRemoval(pendingRemoval)
            }
            return
        }
        guard let id = pressed?.id else { return }
        if ghost == nil {
            pressed = nil
            board.selection = nil
            if !didHold, board.hit(board.convert(point, from: self)) == id {
                if editMode == .off { open(id) }
                else if library.arrangement.folders[id] != nil && editMode == .held {
                    open(id)
                }
            }
            return
        }
        moveDrag(to: point)
        let drop = destination(at: point, source: id)
        let page = board.page
        var created: String?
        var anchor = id
        library.change { layout in
            switch drop {
            case .group(let index):
                let target = board.items[index]
                let isNew = layout.folders[target] == nil
                if let result = layout.group(id, onto: target) {
                    anchor = result
                    if isNew { created = result }
                }
            case .insert(let index):
                if let folderID {
                    layout.move(id, into: folderID, toPage: page, index: index)
                } else {
                    layout.move(id, toPage: page, index: index)
                }
            }
        }
        if let i = library.arrangement.pages.firstIndex(where: { $0.contains(anchor) }) { lastPage = i }
        reload()
        // Removing the last item on an earlier page can shift the destination.
        if folderID != nil, !board.items.contains(id),
           let destination = board.pages.firstIndex(where: { $0.contains(id) }) {
            board.turn(to: destination, animated: false)
        }
        if let created { open(created) }
    }

    func cancelDrag() {
        hover(over: nil)
        didHold = false
        holdTimer?.invalidate()
        holdTimer = nil
        pendingRemoval = nil
        edgeTimer?.invalidate()
        edgeTimer = nil
        edgeDirection = 0
        pressed = nil
        guard let ghost else { return }
        ghost.removeFromSuperview()
        self.ghost = nil
        home.markDrop(nil, source: nil)
        folderBoard.markDrop(nil, source: nil)
        lastPage = min(lastPage, library.arrangement.pages.count - 1)
    }
}
