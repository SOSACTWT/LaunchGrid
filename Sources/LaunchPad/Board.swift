import AppKit
import LaunchCore

final class Tile: Canvas {
    let id: String
    private let title: String
    private let images: [NSImage]
    private let appIDs: [String]
    private let isFolder: Bool
    var diameter: CGFloat
    var selected = false { didSet { if oldValue != selected { needsDisplay = true } } }
    var grouping = false { didSet { if oldValue != grouping { needsDisplay = true } } }
    private(set) var showsRemove = false
    var onPress: (() -> Void)?

    init(id: String, folder: Folder?, catalog: Catalog, diameter: CGFloat) {
        self.id = id
        self.diameter = diameter
        self.title = folder?.name ?? catalog.app(id)?.name ?? id
        self.isFolder = folder != nil
        self.appIDs = folder.map { Array(($0.pages.first ?? []).prefix(9)) } ?? [id]
        self.images = appIDs.map { catalog.icon($0) }
        super.init(frame: .zero)
        self.wantsLayer = true
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(folder == nil ? title : "文件夹，" + title)
    }

    required init?(coder: NSCoder) { fatalError() }
    override func accessibilityPerformPress() -> Bool { onPress?(); return true }

    static func removalBadge(for icon: CGRect) -> CGRect {
        let side = min(23, max(17, icon.width * 0.235))
        return CGRect(x: icon.minX + icon.width * 0.13 - side / 2,
                      y: icon.minY + icon.height * 0.13 - side / 2, width: side, height: side)
    }

    func setEditing(_ active: Bool, removable: Bool) {
        if showsRemove != removable {
            showsRemove = removable
            needsDisplay = true
        }
        guard let layer else { return }
        layer.removeAnimation(forKey: "wiggle")
        guard active, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let angle = CGFloat.random(in: 0.014...0.024)
        let wave = CAKeyframeAnimation(keyPath: "transform.rotation.z")
        wave.values = [-angle, angle, -angle]
        wave.duration = .random(in: 0.22...0.27)
        wave.timeOffset = .random(in: 0...wave.duration)
        wave.repeatCount = .infinity
        wave.timingFunctions = Array(repeating: CAMediaTimingFunction(name: .easeInEaseOut), count: 2)
        layer.add(wave, forKey: "wiggle")
    }

    override func draw(_ dirtyRect: NSRect) {
        let d = diameter
        let imageRect = CGRect(x: round((bounds.width - d) / 2),
                               y: round((bounds.height - d) / 2 - min(11, bounds.height * 0.09)),
                               width: d, height: d)
        if selected || grouping {
            let box = NSBezierPath(roundedRect: imageRect.insetBy(dx: -2, dy: -2),
                                  xRadius: d * 0.235, yRadius: d * 0.235)
            NSColor.white.withAlphaComponent(grouping ? 0.46 : 0.17).setFill()
            box.fill()
            NSColor.white.withAlphaComponent(grouping ? 0.65 : 0.24).setStroke()
            box.lineWidth = grouping ? 1.5 : 0.7
            box.stroke()
        }
        NSGraphicsContext.current?.imageInterpolation = .high
        if !isFolder {
            paint(0, in: imageRect)
        } else {
            let rect = imageRect.insetBy(dx: d * 0.095, dy: d * 0.095)
            let box = NSBezierPath(roundedRect: rect, xRadius: d * 0.183, yRadius: d * 0.183)
            NSColor.white.withAlphaComponent(0.47).setFill()
            box.fill()
            let sub = rect.insetBy(dx: d * 0.087, dy: d * 0.087)
            let unit = sub.width / 3
            for i in images.indices {
                let tile = CGRect(x: sub.minX + CGFloat(i % 3) * unit, y: sub.minY + CGFloat(i / 3) * unit,
                                  width: unit, height: unit)
                paint(i, in: tile)
            }
        }

        if showsRemove {
            let badge = Tile.removalBadge(for: imageRect)
            NSColor(white: 0.92, alpha: 0.96).setFill()
            NSBezierPath(ovalIn: badge).fill()
            let cross = NSBezierPath()
            let r = badge.insetBy(dx: badge.width * 0.32, dy: badge.height * 0.32)
            cross.move(to: r.origin)
            cross.line(to: CGPoint(x: r.maxX, y: r.maxY))
            cross.move(to: CGPoint(x: r.maxX, y: r.minY))
            cross.line(to: CGPoint(x: r.minX, y: r.maxY))
            cross.lineWidth = 1.6
            cross.lineCapStyle = .round
            NSColor(white: 0.21, alpha: 1).setStroke()
            cross.stroke()
        }

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        paragraph.alignment = .center
        let shadow = NSShadow()
        shadow.shadowOffset = CGSize(width: 0, height: -1)
        shadow.shadowBlurRadius = 3
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.68)
        let attributes: [NSAttributedString.Key: Any] = [
            .foregroundColor: NSColor.white,
            .font: NSFont.systemFont(ofSize: min(16, max(11, min(13, bounds.height * 0.105), bounds.height * 0.079))),
            .paragraphStyle: paragraph,
            .shadow: shadow
        ]
        let text = CGRect(x: 3, y: min(round(imageRect.maxY + 1), bounds.height - 18),
                          width: bounds.width - 6, height: 20)
        (title as NSString).draw(in: text, withAttributes: attributes)
    }

    private func paint(_ index: Int, in rect: CGRect) {
        images[index].draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        // The system may return a tiny month grid instead of Calendar's live Dock tile.
        if appIDs[index] == "com.apple.iCal" {
            let sheet = CGRect(x: rect.minX + rect.width * 0.17, y: rect.minY + rect.height * 0.354,
                               width: rect.width * 0.66, height: rect.height * 0.465)
            NSGradient(starting: .white, ending: NSColor(white: 0.977, alpha: 1))?
                .draw(in: NSBezierPath(roundedRect: sheet, xRadius: rect.width * 0.05,
                                       yRadius: rect.width * 0.05), angle: 90)
            let today = Date()
            let day = Calendar.current.component(.day, from: today)
            let month = today.formatted(.dateTime.month(.abbreviated))
            for (text, center, size, color) in [(month, 0.196, 0.119, NSColor.white),
                                                (String(day), 0.585, 0.49, NSColor.black)] {
                let attributes: [NSAttributedString.Key: Any] = [
                    .font: NSFont.systemFont(ofSize: rect.height * size, weight: center < 0.3 ? .semibold : .light),
                    .foregroundColor: color
                ]
                let glyphs = NSAttributedString(string: text, attributes: attributes)
                let measured = glyphs.size()
                glyphs.draw(at: CGPoint(x: rect.midX - measured.width / 2,
                                        y: rect.minY + rect.height * center - measured.height / 2))
            }
        }
    }
}

final class Dots: Canvas {
    var count = 1 { didSet { needsDisplay = true } }
    var page = 0 { didSet { needsDisplay = true } }

    private var spacing: CGFloat { min(20, bounds.width / CGFloat(max(count, 1))) }
    private var start: CGFloat { bounds.midX - CGFloat(count) * spacing / 2 }
    func index(at p: CGPoint) -> Int? {
        guard count > 1, bounds.contains(p), p.x >= start, p.x < start + spacing * CGFloat(count) else { return nil }
        return Int((p.x - start) / spacing)
    }
    override func draw(_ dirtyRect: NSRect) {
        guard count > 1 else { return }
        for i in 0..<count {
            let x = start + (CGFloat(i) + 0.5) * spacing
            let r: CGFloat = min(3.8, spacing * 0.32)
            NSColor.white.withAlphaComponent(page == i ? 1 : 0.31).setFill()
            NSBezierPath(ovalIn: CGRect(x: x - r, y: bounds.midY - r, width: r * 2, height: r * 2)).fill()
        }
    }
}

/// All icons share a sliding strip with a bounded cache of neighboring pages.
final class Board: Canvas {
    private let strip = Canvas()
    private var preview: (page: Int, drop: Grid.Drop, id: String)?
    private var tiles: [String: Tile] = [:]
    private(set) var page = 0
    private(set) var pages: [[String]] = [[]]
    var items: [String] { pages[page] }
    private let style: Grid.Style
    let dots = Dots()
    var grid: Grid { Grid(bounds: bounds, style: style) }
    var onPress: ((String) -> Void)?
    var selection: Int? { didSet { highlight() } }
    var editing = false {
        didSet { if editing != oldValue { updateEditing() } }
    }
    var covered = false {
        didSet {
            setAccessibilityHidden(covered)
            for tile in tiles.values { tile.setAccessibilityElement(!covered && items.contains(tile.id)) }
        }
    }
    private var catalog: Catalog?
    private var folders: [String: Folder] = [:]

    init(style: Grid.Style = .home) {
        self.style = style
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        strip.wantsLayer = true
        addSubview(strip)
    }
    required init?(coder: NSCoder) { fatalError() }

    private static let snapKey = "pageSnap"
    private var dragStart: CGFloat?
    private var generation = 0
    private var mounted = Set<Int>()

    /// Offset relative to the committed page, including any in-flight snap.
    var visibleOffset: CGFloat {
        guard let layer = strip.layer else { return 0 }
        if layer.animation(forKey: Self.snapKey) != nil, let presented = layer.presentation() {
            // A second swipe can start before the new frame origin reaches the screen.
            return presented.frame.minX + presented.sublayerTransform.m41 - layer.frame.minX
        }
        return layer.sublayerTransform.m41
    }

    func reset(folder: Folder, page: Int, catalog: Catalog) {
        reset(pages: folder.pages, page: page, folders: [:], catalog: catalog)
    }

    func reset(pages: [[String]], page: Int, folders: [String: Folder], catalog: Catalog) {
        self.catalog = catalog
        preview = nil
        self.pages = pages.isEmpty ? [[]] : pages
        self.folders = folders
        self.page = min(max(0, page), self.pages.count - 1)
        dots.count = self.pages.count
        tiles.values.forEach { $0.removeFromSuperview() }
        tiles.removeAll()
        mounted.removeAll()
        strip.frame = CGRect(x: 0, y: 0, width: bounds.width * CGFloat(self.pages.count), height: bounds.height)
        for p in [self.page, self.page - 1, self.page + 1] where self.pages.indices.contains(p) {
            mount(p)
        }
        turn(to: self.page, animated: false)
    }

    private func mount(_ p: Int, deadline: CFTimeInterval = .infinity) {
        guard !mounted.contains(p), let catalog else { return }
        let g = grid
        for (i, id) in pages[p].enumerated() where tiles[id] == nil {
            let tile = Tile(id: id, folder: folders[id], catalog: catalog, diameter: g.iconSize)
            tiles[id] = tile
            tile.onPress = { [weak self] in self?.onPress?(id) }
            tile.setAccessibilityElement(!covered && p == page)
            tile.frame = g.cell(i).offsetBy(dx: bounds.width * CGFloat(p), dy: 0).integral
            strip.addSubview(tile)
            if editing && p == page { tile.setEditing(true, removable: catalog.app(id)?.canMoveToTrash == true) }
            if deadline.isFinite, CACurrentMediaTime() >= deadline { return }
        }
        mounted.insert(p)
    }

    /// Warm up to two pages in either direction. Slice icon lookup across
    /// run-loop turns and retire distant tiles only after the motion finishes.
    private func prepareNeighbors(after delay: TimeInterval, generation token: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, token == self.generation else { return }
            let deadline = CACurrentMediaTime() + 0.0018
            for p in [self.page + 1, self.page - 1, self.page + 2, self.page - 2]
                where self.pages.indices.contains(p) && !self.mounted.contains(p) {
                self.mount(p, deadline: deadline)
                if CACurrentMediaTime() >= deadline {
                    self.prepareNeighbors(after: 0.009, generation: token)
                    return
                }
            }
            self.trimDistantPages(generation: token)
        }
    }

    private func trimDistantPages(generation token: Int) {
        guard pages.count > 3 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self, token == self.generation, self.dragStart == nil else { return }
            for p in self.pages.indices where abs(p - self.page) > 2 {
                for id in self.pages[p] { self.tiles.removeValue(forKey: id)?.removeFromSuperview() }
                self.mounted.remove(p)
            }
        }
    }

    func turn(to newPage: Int, animated: Bool, velocity: CGFloat = 0) {
        guard catalog != nil, let layer = strip.layer else { return }
        let previous = page
        let next = min(max(0, newPage), pages.count - 1)
        let start = visibleOffset + CGFloat(next - previous) * bounds.width
        dragStart = nil
        page = next
        if selection != nil { selection = nil }
        dots.page = page
        if previous != page {
            // The target is normally already resident. Never scan or reposition
            // every tile on the frame where the fingers lift.
            mount(page)
            for id in pages[previous] { tiles[id]?.setAccessibilityElement(false) }
            for id in items { tiles[id]?.setAccessibilityElement(!covered) }
            if editing { updateEditing() }
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.removeAnimation(forKey: Self.snapKey)
        strip.setFrameOrigin(CGPoint(x: -CGFloat(page) * bounds.width, y: 0))
        layer.sublayerTransform = CATransform3DIdentity
        if animated, abs(start) > 0.5, abs(next - previous) <= 1,
           !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let snap = PageSnap(distance: -start, width: bounds.width, velocity: velocity)
            let animation = CABasicAnimation(keyPath: "sublayerTransform")
            animation.fromValue = CATransform3DMakeTranslation(start, 0, 0)
            animation.toValue = CATransform3DIdentity
            animation.duration = snap.duration
            animation.timingFunction = CAMediaTimingFunction(controlPoints: PageSnap.initialX, snap.initialY, 0.31, 1)
            if let fps = window?.screen?.maximumFramesPerSecond, fps > 60 {
                animation.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: Float(fps), preferred: Float(fps))
            }
            layer.add(animation, forKey: Self.snapKey)
        }
        CATransaction.commit()
        generation &+= 1
        prepareNeighbors(after: 0, generation: generation)
    }

    func slide(by travel: CGFloat) {
        guard let layer = strip.layer else { return }
        let starting = dragStart == nil
        if starting { dragStart = visibleOffset }
        let x = PageMotion.offset(start: dragStart ?? 0, travel: travel, width: bounds.width,
                                  page: page, count: pages.count)
        // A fast re-swipe can outrun the asynchronous warm-up in either direction.
        if x < 0, page + 1 < pages.count { mount(page + 1) }
        if x > 0, page > 0 { mount(page - 1) }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if starting { layer.removeAnimation(forKey: Self.snapKey) }
        layer.sublayerTransform = CATransform3DMakeTranslation(x, 0, 0)
        CATransaction.commit()
    }

    func stopSliding() {
        dragStart = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        strip.layer?.removeAnimation(forKey: Self.snapKey)
        strip.layer?.sublayerTransform = CATransform3DIdentity
        CATransaction.commit()
    }

    func hit(_ point: CGPoint) -> String? {
        grid.hit(at: point, count: items.count).map { items[$0] }
    }

    private func updateEditing() {
        let current = Set(items)
        for (id, tile) in tiles {
            let active = editing && current.contains(id)
            tile.setEditing(active, removable: active && catalog?.app(id)?.canMoveToTrash == true)
        }
    }

    func removalTarget(at point: CGPoint) -> String? {
        guard editing, grid.area.contains(point) else { return nil }
        let index = grid.slot(at: point)
        guard items.indices.contains(index), tiles[items[index]]?.showsRemove == true,
              Tile.removalBadge(for: grid.icon(index)).insetBy(dx: -2, dy: -2).contains(point) else { return nil }
        return items[index]
    }

    /// Move only on a change of slot, never once per mouseDragged event.
    /// Hit testing stays in the original grid until the model commits the drop.
    func markDrop(_ drop: Grid.Drop?, source: String?) {
        if preview?.page == page, preview?.drop == drop, preview?.id == source { return }
        if let old = preview, old.page != page || drop == nil {
            positionTiles(on: old.page, drop: nil, source: nil)
            tiles[old.id]?.alphaValue = 1
        }
        guard let drop, let source else { preview = nil; return }
        preview = (page, drop, source)
        positionTiles(on: page, drop: drop, source: source)
        tiles[source]?.alphaValue = 0
    }

    private func positionTiles(on p: Int, drop: Grid.Drop?, source: String?) {
        let g = grid
        let ids = pages[p]
        let slots: [Int?]
        if case .insert(let index) = drop {
            slots = DragPreview.slots(count: ids.count, source: source.flatMap { ids.firstIndex(of: $0) },
                                      insertion: index, capacity: g.capacity)
        } else {
            slots = ids.indices.map { $0 }
        }
        for (index, id) in ids.enumerated() {
            guard let tile = tiles[id] else { continue }
            tile.grouping = drop == .group(index)
            tile.alphaValue = id == source || slots[index] == nil ? 0 : 1
            let frame = g.cell(slots[index] ?? index).offsetBy(dx: bounds.width * CGFloat(p), dy: 0).integral
            if tile.frame != frame {
                tile.animate(0.16) { $0.frame = frame }
            }
        }
    }

    private func highlight() {
        let selected = selection.flatMap { items.indices.contains($0) ? items[$0] : nil }
        for tile in tiles.values { tile.selected = tile.id == selected }
    }
}
