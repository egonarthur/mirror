// Renders the app icon (AppIcon.icns) with AppKit. Usage: swift scripts/make-icon.swift <output-dir>
import AppKit

let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."
let iconset = outDir + "/AppIcon.iconset"
try? FileManager.default.removeItem(atPath: iconset)
try FileManager.default.createDirectory(atPath: iconset, withIntermediateDirectories: true)

func render(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px)
    let inset = s * 0.1
    let rect = NSRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let path = NSBezierPath(roundedRect: rect, xRadius: rect.width * 0.225, yRadius: rect.width * 0.225)
    NSGraphicsContext.current?.cgContext.setShadow(offset: CGSize(width: 0, height: -s * 0.01), blur: s * 0.03,
                                                    color: NSColor.black.withAlphaComponent(0.3).cgColor)
    NSGradient(colors: [NSColor(calibratedRed: 0.20, green: 0.48, blue: 0.98, alpha: 1),
                        NSColor(calibratedRed: 0.10, green: 0.25, blue: 0.62, alpha: 1)])!.draw(in: path, angle: -90)
    NSGraphicsContext.current?.cgContext.setShadow(offset: .zero, blur: 0, color: nil)

    // Mirror line.
    let mid = rect.midY
    NSColor.white.withAlphaComponent(0.35).setStroke()
    let line = NSBezierPath()
    line.move(to: NSPoint(x: rect.minX + rect.width * 0.18, y: mid))
    line.line(to: NSPoint(x: rect.maxX - rect.width * 0.18, y: mid))
    line.lineWidth = max(1, s * 0.008)
    line.stroke()

    // Drive symbol above, its reflection below.
    let config = NSImage.SymbolConfiguration(pointSize: s * 0.26, weight: .semibold)
    if let sym = NSImage(systemSymbolName: "externaldrive.fill", accessibilityDescription: nil)?.withSymbolConfiguration(config) {
        let tinted = NSImage(size: sym.size, flipped: false) { r in
            sym.draw(in: r)
            NSColor.white.set()
            r.fill(using: .sourceAtop)
            return true
        }
        let w = tinted.size.width, h = tinted.size.height
        let x = rect.midX - w / 2
        tinted.draw(in: NSRect(x: x, y: mid + s * 0.035, width: w, height: h))
        let ctx = NSGraphicsContext.current!.cgContext
        ctx.saveGState()
        ctx.translateBy(x: 0, y: mid * 2)
        ctx.scaleBy(x: 1, y: -1)
        tinted.draw(in: NSRect(x: x, y: mid + s * 0.035, width: w, height: h), from: .zero, operation: .sourceOver, fraction: 0.35)
        ctx.restoreGState()
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for size in [16, 32, 128, 256, 512] {
    try render(size).write(to: URL(fileURLWithPath: "\(iconset)/icon_\(size)x\(size).png"))
    try render(size * 2).write(to: URL(fileURLWithPath: "\(iconset)/icon_\(size)x\(size)@2x.png"))
}
print(iconset)
