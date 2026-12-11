// Deterministic vector artwork rendered by AppKit; no fonts, external assets or user data.
// Usage: swift scripts/make-icon.swift <output-dir>
import AppKit

let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."
let iconset = outDir + "/AppIcon.iconset"
try? FileManager.default.removeItem(atPath: iconset)
try FileManager.default.createDirectory(atPath: iconset, withIntermediateDirectories: true)

func color(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
}

func render(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    defer { NSGraphicsContext.restoreGraphicsState() }
    let ctx = NSGraphicsContext.current!.cgContext
    let s = CGFloat(px)
    ctx.setAllowsAntialiasing(true)
    let tileRect = NSRect(x: s * 0.09, y: s * 0.09, width: s * 0.82, height: s * 0.82)
    let tile = NSBezierPath(roundedRect: tileRect, xRadius: s * 0.184, yRadius: s * 0.184)
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.012), blur: s * 0.025,
                  color: color(0.02, 0.06, 0.16, 0.28).cgColor)
    NSGradient(colors: [color(0.15, 0.35, 0.77), color(0.055, 0.14, 0.37)])!.draw(in: tile, angle: -78)
    ctx.setShadow(offset: .zero, blur: 0, color: nil)

    // A quiet rim gives the tile definition on both light and dark desktops.
    color(1, 1, 1, 0.17).setStroke()
    tile.lineWidth = max(0.5, s * 0.0015)
    tile.stroke()

    let stroke = max(1.25, s * 0.034)
    let corner = s * 0.060
    let backRect = NSRect(x: s * 0.413, y: s * 0.254, width: s * 0.333, height: s * 0.363)
    let back = NSBezierPath(roundedRect: backRect, xRadius: corner, yRadius: corner)
    color(0.31, 0.72, 0.97, 0.16).setFill()
    back.fill()
    color(0.43, 0.81, 1).setStroke()
    back.lineWidth = stroke
    back.stroke()

    // The source pane sits in front of its echo. No bidirectional arrows or literal hardware.
    let frontRect = NSRect(x: s * 0.254, y: s * 0.395, width: s * 0.333, height: s * 0.363)
    let front = NSBezierPath(roundedRect: frontRect, xRadius: corner, yRadius: corner)
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.012), blur: s * 0.022,
                  color: color(0.015, 0.04, 0.12, 0.32).cgColor)
    NSGradient(colors: [color(0.16, 0.34, 0.67), color(0.10, 0.23, 0.48)])!.draw(in: front, angle: -90)
    ctx.setShadow(offset: .zero, blur: 0, color: nil)
    color(0.96, 0.985, 1).setStroke()
    front.lineWidth = stroke
    front.stroke()

    return rep.representation(using: .png, properties: [:])!
}

for size in [16, 32, 128, 256, 512] {
    try render(size).write(to: URL(fileURLWithPath: "\(iconset)/icon_\(size)x\(size).png"))
    try render(size * 2).write(to: URL(fileURLWithPath: "\(iconset)/icon_\(size)x\(size)@2x.png"))
}
print(iconset)
