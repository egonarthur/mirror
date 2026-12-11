// Finder draws the real, draggable icons over this image.
import AppKit

let size = NSSize(width: 540, height: 235)
let canvas = NSRect(origin: .zero, size: size)
let bitmap = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
)!
bitmap.size = size
let graphics = NSGraphicsContext(bitmapImageRep: bitmap)!
NSGraphicsContext.current = graphics

func color(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat) -> NSColor {
    NSColor(srgbRed: red, green: green, blue: blue, alpha: 1)
}

NSGradient(colors: [color(0.94, 0.96, 0.99), color(0.98, 0.985, 1)])!.draw(in: canvas, angle: -90)

// Align with the icon artwork, including Finder's vertical offset.
let center = NSPoint(x: size.width / 2, y: size.height - 112)
let arrow = NSBezierPath()
arrow.move(to: NSPoint(x: center.x - 28, y: center.y))
arrow.line(to: NSPoint(x: center.x + 28, y: center.y))
arrow.move(to: NSPoint(x: center.x + 15, y: center.y + 13))
arrow.line(to: NSPoint(x: center.x + 28, y: center.y))
arrow.line(to: NSPoint(x: center.x + 15, y: center.y - 13))
arrow.lineWidth = 3.5
arrow.lineCapStyle = .round
arrow.lineJoinStyle = .round
color(0.30, 0.42, 0.61).setStroke()
arrow.stroke()

try bitmap.representation(using: .tiff, properties: [.compressionMethod: NSBitmapImageRep.TIFFCompression.lzw.rawValue])!
    .write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
