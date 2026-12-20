import AppKit

enum DockDrag {
    /// All coordinates here are in AppKit screen space, with Y increasing upward.
    static func contains(_ point: CGPoint, frame: CGRect, visibleFrame visible: CGRect) -> Bool {
        guard frame.contains(point), !visible.isEmpty, !visible.contains(point) else { return false }
        // Ignore the menu bar and tiny slivers reserved for an auto-hidden Dock.
        // Leave the corners available for page turns.
        let minimumInset: CGFloat = 12
        let corner: CGFloat = 35
        if visible.minY - frame.minY >= minimumInset, point.y < visible.minY {
            return point.x >= visible.minX + corner && point.x < visible.maxX - corner
        }
        guard point.y >= visible.minY + corner, point.y < visible.maxY - corner else { return false }
        return (visible.minX - frame.minX >= minimumInset && point.x < visible.minX)
            || (frame.maxX - visible.maxX >= minimumInset && point.x >= visible.maxX)
    }

    static func operations(for context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? [.copy, .link] : []
    }
}

extension Launcher: NSDraggingSource {
    /// When the Dock is on a side, start paging at the edge of the usable desktop.
    var homePagingFrame: CGRect {
        guard let window, let screen = window.screen else { return bounds }
        return convert(window.convertFromScreen(screen.visibleFrame), from: nil)
    }

    func handOffToDockIfNeeded(_ event: NSEvent, id: String, point: CGPoint) -> Bool {
        guard event.type == .leftMouseDragged, let ghost, ghost.id == id,
              let window, event.window === window, let screen = window.screen else { return false }
        let screenPoint = window.convertPoint(toScreen: convert(point, to: nil))
        guard DockDrag.contains(screenPoint, frame: screen.frame, visibleFrame: screen.visibleFrame),
              let app = library.catalog.app(id), app.url.isFileURL, app.url.pathExtension.lowercased() == "app",
              (try? app.url.resourceValues(forKeys: [.isApplicationKey]).isApplication) == true else { return false }

        let item = NSDraggingItem(pasteboardWriter: app.url as NSURL)
        let side = ghost.diameter
        item.setDraggingFrame(CGRect(x: point.x - side / 2, y: point.y - side / 2, width: side, height: side),
                              contents: library.catalog.icon(id))
        // Clear the in-grid drag and any provisional page before AppKit takes over.
        reload()
        let session = beginDraggingSession(with: [item], event: event, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = false
        return true
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        DockDrag.operations(for: context)
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        if operation.contains(.link) || operation.contains(.copy) { onDismiss?() }
    }
}
