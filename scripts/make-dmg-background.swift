import AppKit

let size = NSSize(width: 560, height: 320)
let canvas = NSRect(origin: .zero, size: size)
let bitmap = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
)!
bitmap.size = size
let graphics = NSGraphicsContext(bitmapImageRep: bitmap)!
NSGraphicsContext.current = graphics

// Keep Finder's draggable items and their labels on a light, uncluttered surface.
NSColor(white: 0.97, alpha: 1).setFill()
canvas.fill()

// Enlarge the actual icon across the header, cropping out its rounded tile edges.
let header = NSRect(x: 0, y: 204, width: size.width, height: 116)
let icon = NSImage(contentsOfFile: CommandLine.arguments[2])!
NSColor(srgbRed: 0.105, green: 0.105, blue: 0.105, alpha: 1).setFill()
header.fill()
NSGraphicsContext.saveGraphicsState()
NSRect(x: 320, y: header.minY, width: 240, height: header.height).clip()
icon.draw(in: NSRect(x: 272, y: 94, width: 336, height: 336),
          from: .zero, operation: .sourceOver, fraction: 0.27)
NSGraphicsContext.restoreGraphicsState()

func label(_ text: String, y: CGFloat, font: NSFont, white: CGFloat, kern: CGFloat) {
    let line = NSAttributedString(string: text, attributes: [
        .font: font, .foregroundColor: NSColor(white: white, alpha: 1), .kern: kern
    ])
    line.draw(at: NSPoint(x: 32, y: y))
}
label("mirror", y: 254, font: .systemFont(ofSize: 34, weight: .medium), white: 1, kern: -1.1)
label("Arraste o Mirror para a pasta Aplicativos.", y: 231,
      font: .systemFont(ofSize: 14), white: 0.83, kern: 0)

// Finder adds 23 pt to the icon positions in make-dmg.sh.
let center = NSPoint(x: size.width / 2, y: size.height - 208)
let arrow = NSBezierPath()
arrow.move(to: NSPoint(x: center.x - 36, y: center.y))
arrow.line(to: NSPoint(x: center.x + 36, y: center.y))
arrow.move(to: NSPoint(x: center.x + 25, y: center.y + 11))
arrow.line(to: NSPoint(x: center.x + 36, y: center.y))
arrow.line(to: NSPoint(x: center.x + 25, y: center.y - 11))
arrow.lineWidth = 3
arrow.lineCapStyle = .round
arrow.lineJoinStyle = .round
NSColor(white: 0.2, alpha: 1).setStroke()
arrow.stroke()

try bitmap.representation(using: .tiff, properties: [.compressionMethod: NSBitmapImageRep.TIFFCompression.lzw.rawValue])!
    .write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
