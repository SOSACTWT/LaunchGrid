#!/usr/bin/env swift
// Rebuild the icon with `swift Packaging/DrawIcon.swift`.
import AppKit

private func rgb(_ hex: Int, _ opacity: CGFloat = 1) -> NSColor {
    func channel(_ shift: Int) -> CGFloat { CGFloat((hex >> shift) & 255) / 255 }
    return NSColor(srgbRed: channel(16), green: channel(8), blue: channel(0), alpha: opacity)
}

/// Coordinates are in a 1024-point, bottom-left-origin canvas.
private func squircle(x: CGFloat, y: CGFloat, side: CGFloat) -> NSBezierPath {
    let path = NSBezierPath()
    for turn in 0..<4 {
        func point(_ a: CGFloat, _ b: CGFloat) -> NSPoint {
            let r = side / 2
            let dx = [a, b, -a, -b][turn] * r
            let dy = [b, -a, -b, a][turn] * r
            return NSPoint(x: x + dx, y: y + dy)
        }
        if turn == 0 { path.move(to: point(0, 1)) }
        path.line(to: point(0.38, 1))
        path.curve(to: point(1, 0.38), controlPoint1: point(0.82, 1), controlPoint2: point(1, 0.82))
    }
    path.close()
    return path
}

private func render(_ pixels: Int) -> Data {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                                  bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                  colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)!
    let context = NSGraphicsContext.current!.cgContext
    let scale = CGFloat(pixels) / 1024
    context.scaleBy(x: scale, y: scale)

    func shade(_ path: NSBezierPath, _ colors: [NSColor], angle: CGFloat = -90) {
        NSGradient(colors: colors)!.draw(in: path, angle: angle)
    }
    func shadow(_ path: NSBezierPath, color: NSColor, drop: CGFloat, blur: CGFloat) {
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -drop * scale),
                          blur: blur * scale, color: color.cgColor)
        color.setFill()
        path.fill()
        context.restoreGState()
    }

    let shell = squircle(x: 512, y: 512, side: 832)
    shadow(shell, color: rgb(0x000718, 0.52), drop: 19, blur: 31)
    shade(shell, [rgb(0x96acca), rgb(0x44536e), rgb(0x0b1220)])
    let inset = squircle(x: 512, y: 513, side: 820)
    shade(inset, [rgb(0x485a76), rgb(0x24334d), rgb(0x10182c)], angle: -72)
    inset.addClip()

    // The palette travels around the perimeter, leaving a pearl tile at the center.
    let tiles = [
        (0xb6a1ff, 0x7140f6), (0x72d5ff, 0x1565ff), (0x6affea, 0x00b9c4),
        (0xff98d0, 0xeb2986), (0xffffff, 0xd6e6ff), (0xa6fa91, 0x27ca62),
        (0xff9777, 0xff374d), (0xffd56e, 0xff8223), (0xfff58c, 0xffc42e)
    ]
    // Snap the grid to whole pixels and simplify the bevels at menu-sized resolutions.
    let small = pixels < 64
    let spacing: CGFloat = small ? 256 : 240
    for (index, colors) in tiles.enumerated() {
        let x = 512 + spacing * CGFloat(index % 3 - 1)
        let y = 512 + spacing * CGFloat(1 - index / 3)
        let square = squircle(x: x, y: y, side: small ? 192 : 184)
        if !small {
            shadow(square, color: rgb(colors.1, 0.6), drop: -5, blur: 51)
            shadow(square, color: rgb(0x00051a, 0.76), drop: 10, blur: 15)
            shade(square, [rgb(colors.0), rgb(colors.1)])
            shade(square, [rgb(0xffffff, 0.72), rgb(0xffffff, 0.06), rgb(0x031b4c, 0.27)])
        }
        let face = small ? square : squircle(x: x, y: y + 1, side: 177)
        shade(face, [rgb(colors.0), rgb(colors.1)], angle: -78)
    }
    return bitmap.representation(using: .png, properties: [:])!
}

private func buildIcon() throws -> Int32 {
    let files = FileManager.default
    let iconset = files.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".iconset")
    try files.createDirectory(at: iconset, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: iconset) }
    for points in [16, 32, 128, 256, 512] {
        for scale in [1, 2] {
            let name = "icon_\(points)x\(points)" + (scale == 2 ? "@2x" : "") + ".png"
            try render(points * scale).write(to: iconset.appendingPathComponent(name))
        }
    }
    let output = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("LaunchGrid.icns")
    let tool = Process()
    tool.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
    tool.arguments = ["-c", "icns", iconset.path, "-o", output.path]
    try tool.run()
    tool.waitUntilExit()
    return tool.terminationStatus
}

exit(try buildIcon())
