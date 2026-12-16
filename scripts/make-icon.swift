// Deterministic vector artwork rendered by AppKit; no fonts, external assets or user data.
// The mark: two glass bands crossing in an X over a dimmer horizontal bow, joined by a light at the center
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
    [CGPoint(x: 190, y: 75), CGPoint(x: 800, y: 495), CGPoint(x: 800, y: 690), CGPoint(x: 190, y: 270)],
    [CGPoint(x: 800, y: 75), CGPoint(x: 800, y: 270), CGPoint(x: 190, y: 690), CGPoint(x: 190, y: 495)],
]
let bows: [[CGPoint]] = [
    [CGPoint(x: 70, y: 245), CGPoint(x: 540, y: 395), CGPoint(x: 70, y: 545)],
    [CGPoint(x: 930, y: 245), CGPoint(x: 930, y: 545), CGPoint(x: 450, y: 395)],
]
let center = CGPoint(x: 495, y: 383)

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
    let space = CGColorSpace(name: CGColorSpace.sRGB)!

    // Tile: near-black, lit from the top, with a quiet rim for light and dark desktops.
    let tileRect = CGRect(x: s * 0.09, y: s * 0.09, width: s * 0.82, height: s * 0.82)
    let tile = CGPath(roundedRect: tileRect, cornerWidth: s * 0.184, cornerHeight: s * 0.184, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.012), blur: s * 0.025, color: gray(0, 0.35))
    ctx.addPath(tile); ctx.setFillColor(gray(0.03)); ctx.fillPath()
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addPath(tile); ctx.clip()
    let tileGradient = CGGradient(colorsSpace: space, colors: [gray(0.17), gray(0.055), gray(0.015)] as CFArray, locations: [0, 0.55, 1])!
    ctx.drawLinearGradient(tileGradient, start: CGPoint(x: tileRect.midX, y: tileRect.maxY), end: CGPoint(x: tileRect.midX, y: tileRect.minY), options: [])
    let sheen = CGGradient(colorsSpace: space, colors: [gray(1, 0.10), gray(1, 0)] as CFArray, locations: [0, 1])!
    ctx.drawRadialGradient(sheen, startCenter: CGPoint(x: tileRect.midX + s * 0.16, y: tileRect.maxY), startRadius: 0,
                           endCenter: CGPoint(x: tileRect.midX + s * 0.16, y: tileRect.maxY), endRadius: s * 0.55, options: [])
    ctx.restoreGState()
    ctx.addPath(tile); ctx.setStrokeColor(gray(1, 0.16)); ctx.setLineWidth(max(0.5, s * 0.0015)); ctx.strokePath()

    // Mark, centered and slightly above the middle (optical center).
    let markWidth = s * (small ? 0.66 : 0.60)
    let markRect = CGRect(x: s / 2 - markWidth / 2, y: s * 0.515 - markWidth * design.height / design.width / 2,
                          width: markWidth, height: markWidth * design.height / design.width)
    let k = markRect.width / design.width
    let stroke = max(small ? 1.1 : 1, (small ? 34 : 22) * k)

    // Back bow: dim glass.
    for poly in bows {
        let path = polygon(poly, radius: 26, in: markRect)
        ctx.saveGState()
        ctx.addPath(path); ctx.clip()
        let fill = CGGradient(colorsSpace: space, colors: [gray(0.20, 0.9), gray(0.08, 0.9)] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(fill, start: CGPoint(x: markRect.minX, y: markRect.maxY), end: CGPoint(x: markRect.maxX, y: markRect.minY), options: [])
        ctx.restoreGState()
        ctx.addPath(path); ctx.setStrokeColor(gray(0.55, small ? 0.8 : 0.6)); ctx.setLineWidth(stroke * 0.9); ctx.setLineJoin(.round); ctx.strokePath()
    }

    // Front bands: dark glass with a bright silver rim.
    for poly in bands {
        let path = polygon(poly, radius: 30, in: markRect)
        ctx.saveGState()
        ctx.addPath(path); ctx.clip()
        let fill = CGGradient(colorsSpace: space, colors: [gray(0.13, 0.92), gray(0.02, 0.92)] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(fill, start: CGPoint(x: markRect.midX, y: markRect.maxY), end: CGPoint(x: markRect.midX, y: markRect.minY), options: [])
        ctx.restoreGState()
    }
    // Light where the bands cross, drawn before the rims so the edges stay crisp.
    let c = CGPoint(x: markRect.minX + center.x * k, y: markRect.maxY - center.y * k)
    let glow = CGGradient(colorsSpace: space, colors: [gray(1, 0.85), gray(1, 0.28), gray(1, 0)] as CFArray, locations: [0, 0.35, 1])!
    ctx.saveGState()
    ctx.scaleBy(x: 1, y: 1)
    for poly in bands { ctx.addPath(polygon(poly, radius: 30, in: markRect)) }
    ctx.clip()
    ctx.drawRadialGradient(glow, startCenter: c, startRadius: 0, endCenter: c, endRadius: markRect.width * 0.30, options: [])
    ctx.restoreGState()
    let rim = CGGradient(colorsSpace: space, colors: [gray(0.98), gray(0.72), gray(0.92)] as CFArray, locations: [0, 0.5, 1])!
    for poly in bands {
        ctx.saveGState()
        ctx.addPath(polygon(poly, radius: 30, in: markRect))
        ctx.setLineWidth(stroke); ctx.setLineJoin(.round)
        ctx.replacePathWithStrokedPath(); ctx.clip()
        ctx.drawLinearGradient(rim, start: CGPoint(x: markRect.minX, y: markRect.maxY), end: CGPoint(x: markRect.maxX, y: markRect.minY), options: [])
        ctx.restoreGState()
    }

    return rep.representation(using: .png, properties: [:])!
}

for size in [16, 32, 128, 256, 512] {
    try render(size).write(to: URL(fileURLWithPath: "\(iconset)/icon_\(size)x\(size).png"))
    try render(size * 2).write(to: URL(fileURLWithPath: "\(iconset)/icon_\(size)x\(size)@2x.png"))
}
print(iconset)
