// Deterministic vector artwork rendered by AppKit; no fonts, external assets or user data.
// The mark: two crossing bands over a horizontal bow
// (same geometry as MarkGeometry in sources/mirror/components/Identity.swift, 1000 × 770 design space).
// Usage: swift scripts/make-icon.swift <output-dir>
import AppKit

let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."
let iconset = outDir + "/AppIcon.iconset"
try? FileManager.default.removeItem(atPath: iconset)
try FileManager.default.createDirectory(atPath: iconset, withIntermediateDirectories: true)

func gray(_ white: CGFloat, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: white, green: white, blue: white, alpha: alpha)
}

let design = CGSize(width: 1000, height: 770)
let bands: [[CGPoint]] = [
    [CGPoint(x: 195, y: 77.5), CGPoint(x: 805, y: 497.5), CGPoint(x: 805, y: 692.5), CGPoint(x: 195, y: 272.5)],
    [CGPoint(x: 805, y: 77.5), CGPoint(x: 805, y: 272.5), CGPoint(x: 195, y: 692.5), CGPoint(x: 195, y: 497.5)],
]
let bows: [[CGPoint]] = [
    [CGPoint(x: 70, y: 235), CGPoint(x: 550, y: 385), CGPoint(x: 70, y: 535)],
    [CGPoint(x: 930, y: 235), CGPoint(x: 930, y: 535), CGPoint(x: 450, y: 385)],
]

/// Rounded polygon mapped into `rect` (design y grows downward; Core Graphics y grows upward).
func polygon(_ pts: [CGPoint], radius: CGFloat, in rect: CGRect) -> CGPath {
    let k = rect.width / design.width
    let map = { (p: CGPoint) in CGPoint(x: rect.minX + p.x * k, y: rect.maxY - p.y * k) }
    let m = pts.map(map)
    let path = CGMutablePath()
    path.move(to: CGPoint(x: (m[m.count - 1].x + m[0].x) / 2, y: (m[m.count - 1].y + m[0].y) / 2))
    for i in 0..<m.count { path.addArc(tangent1End: m[i], tangent2End: m[(i + 1) % m.count], radius: radius * k) }
    path.closeSubpath()
    return path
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
    let small = px <= 64
    ctx.setAllowsAntialiasing(true)

    // Keep the tile distinct on dark desktops.
    let tileRect = CGRect(x: s * 0.09, y: s * 0.09, width: s * 0.82, height: s * 0.82)
    let tile = CGPath(roundedRect: tileRect, cornerWidth: s * 0.184, cornerHeight: s * 0.184, transform: nil)
    ctx.addPath(tile)
    ctx.setFillColor(gray(0.105))
    ctx.setStrokeColor(gray(0.28))
    ctx.setLineWidth(max(0.5, s * 0.004))
    ctx.drawPath(using: .fillStroke)

    let width = s * (small ? 0.68 : 0.64)
    let height = width * design.height / design.width
    let rect = CGRect(x: (s - width) / 2, y: (s - height) / 2, width: width, height: height)
    ctx.setFillColor(gray(0.46))
    for bow in bows {
        ctx.addPath(polygon(bow, radius: 26, in: rect))
        ctx.fillPath()
    }
    let ribbons = bands.map { polygon($0, radius: 30, in: rect) }
    ctx.setFillColor(gray(0.84))
    for ribbon in ribbons {
        ctx.addPath(ribbon)
        ctx.fillPath()
    }
    // The overlap forms a solid white diamond.
    ctx.addPath(ribbons[0])
    ctx.clip()
    ctx.addPath(ribbons[1])
    ctx.setFillColor(gray(1))
    ctx.fillPath()

    return rep.representation(using: .png, properties: [:])!
}

for size in [16, 32, 128, 256, 512] {
    try render(size).write(to: URL(fileURLWithPath: "\(iconset)/icon_\(size)x\(size).png"))
    try render(size * 2).write(to: URL(fileURLWithPath: "\(iconset)/icon_\(size)x\(size)@2x.png"))
}
print(iconset)
