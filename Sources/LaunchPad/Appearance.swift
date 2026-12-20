import AppKit
import CoreImage
import ImageIO

extension NSView {
    func animate(_ duration: TimeInterval, changes: (NSView) -> Void, completion: (() -> Void)? = nil) {
        guard duration > 0, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            changes(self)
            completion?()
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.72, 0.26, 1)
            changes(animator())
        } completionHandler: { completion?() }
    }

    func zoomIn(from scale: CGFloat, around point: CGPoint? = nil, closing: Bool = false,
                duration: TimeInterval = 0.22) {
        guard let layer, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let center = point ?? CGPoint(x: layer.bounds.midX, y: layer.bounds.midY)
        func transform(_ factor: CGFloat) -> CATransform3D {
            var t = CATransform3DMakeTranslation(center.x, center.y, 0)
            t = CATransform3DScale(t, factor, factor, 1)
            return CATransform3DTranslate(t, -center.x, -center.y, 0)
        }
        let zoom = CABasicAnimation(keyPath: "transform")
        zoom.fromValue = closing ? CATransform3DIdentity : transform(scale)
        zoom.toValue = closing ? transform(scale) : CATransform3DIdentity
        zoom.timingFunction = CAMediaTimingFunction(name: closing ? .easeIn : .easeOut)
        zoom.duration = duration
        layer.add(zoom, forKey: "opening")
    }
}

class Canvas: NSView {
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Animate the folder as one surface. Only its editable title takes clicks.
final class FolderSurface: NSView {
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? {
        let view = super.hitTest(point)
        return view === self ? nil : view
    }
}

/// Sample the wallpaper itself. No capture of other windows or Screen Recording access.
final class Wallpaper: Canvas {
    private var image: NSImage?
    private var source: URL?
    private var modified: Date?

    func update(for screen: NSScreen) {
        let fallback = URL(fileURLWithPath: "/System/Library/CoreServices/DefaultDesktop.heic")
        let url = NSWorkspace.shared.desktopImageURL(for: screen) ?? fallback
        let stamp = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        guard source != url || modified != stamp || image == nil else { return }
        source = url
        modified = stamp
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let cg = Self.blur(url) ?? Self.blur(fallback) else { return }
            DispatchQueue.main.async {
                guard let self, self.source == url else { return }
                self.image = NSImage(cgImage: cg, size: .zero)
                self.needsDisplay = true
            }
        }
    }

    private static func blur(_ url: URL) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 640,
            kCGImageSourceCreateThumbnailWithTransform: true
        ]
        guard let file = CGImageSourceCreateWithURL(url as CFURL, nil),
              let thumb = CGImageSourceCreateThumbnailAtIndex(file, 0, options as CFDictionary) else { return nil }
        let source = CIImage(cgImage: thumb)
        let soft = source.clampedToExtent().applyingGaussianBlur(sigma: 14)
            .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.25])
        return CIContext(options: [.cacheIntermediates: false]).createCGImage(soft, from: source.extent)
    }

    override func draw(_ dirtyRect: NSRect) {
        if let image {
            let ratio = max(bounds.width / image.size.width, bounds.height / image.size.height)
            let w = image.size.width * ratio
            let h = image.size.height * ratio
            image.draw(in: CGRect(x: bounds.midX - w / 2, y: bounds.midY - h / 2, width: w, height: h),
                       from: .zero, operation: .copy, fraction: 1, respectFlipped: true, hints: nil)
            NSColor.black.withAlphaComponent(0.31).setFill()
            bounds.fill(using: .sourceOver)
        } else {
            NSGradient(starting: NSColor(srgbRed: 0.22, green: 0.35, blue: 0.53, alpha: 1),
                       ending: NSColor(srgbRed: 0.1, green: 0.15, blue: 0.26, alpha: 1))?.draw(in: bounds, angle: 60)
        }
    }
}

final class SearchBox: NSView {
    let input = NSTextField()
    private let symbol = NSImageView()
    private let prompt = NSTextField(labelWithString: "搜索")
    private let clear = NSButton()
    var onClear: (() -> Void)?
    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.white.withAlphaComponent(0.07).cgColor
        layer?.borderColor = NSColor.white.withAlphaComponent(0.24).cgColor
        layer?.borderWidth = 0.5
        layer?.cornerRadius = 4
        symbol.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)
        symbol.contentTintColor = .white.withAlphaComponent(0.9)
        prompt.textColor = .white.withAlphaComponent(0.65)
        prompt.font = .systemFont(ofSize: 14, weight: .light)
        prompt.sizeToFit()
        input.focusRingType = .none
        input.isBezeled = false
        input.drawsBackground = false
        input.textColor = .white
        input.font = .systemFont(ofSize: 14)
        input.cell?.isScrollable = true
        input.cell?.wraps = false
        input.setAccessibilityLabel("搜索应用")
        clear.isBordered = false
        clear.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "清除搜索")
        clear.contentTintColor = .white.withAlphaComponent(0.85)
        clear.target = self
        clear.action = #selector(clearText)
        for child in [input, symbol, prompt, clear] { addSubview(child) }
    }

    required init?(coder: NSCoder) { fatalError() }
    @objc private func clearText() { onClear?() }

    func refresh(focused: Bool) {
        layer?.borderColor = NSColor.white.withAlphaComponent(focused ? 0.48 : 0.24).cgColor
        let empty = (input.currentEditor()?.string ?? input.stringValue).isEmpty
        prompt.isHidden = !empty || focused
        clear.isHidden = empty
        let x = prompt.isHidden ? 8 : round(bounds.midX - (prompt.frame.width + 20) / 2)
        symbol.frame = CGRect(x: x, y: 6, width: 14, height: 14)
        prompt.setFrameOrigin(CGPoint(x: x + 19, y: 5))
        input.frame = CGRect(x: 25, y: 4, width: bounds.width - 50, height: 19)
        clear.frame = CGRect(x: bounds.width - 22, y: 4, width: 18, height: 18)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let match = super.hitTest(point) else { return nil }
        if match === clear || (prompt.isHidden && match.isDescendant(of: input)) { return match }
        return self
    }

    override func mouseDown(with event: NSEvent) {
        // NSTextField can start editing only on the first keystroke. Move
        // the centered placeholder away as soon as the user places the caret.
        if window?.makeFirstResponder(input) == true { refresh(focused: true) }
    }
}
