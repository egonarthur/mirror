// Background of the installer window, in the app's identity: off-white canvas, hairlines, a metal arrow
// (the progress-bar gradient) and a short caption. Finder draws the real, draggable icons and their names
// over this image; the canvas stays light so those names (drawn in dark text) remain readable.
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

func gray(_ hex: Int, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

// Canvas: the app's light background, with soft light at the center (the logo's glow).
gray(0xF7F7F7).setFill()
canvas.fill()
// Icons sit 112 pt below the top edge (Finder's offset included).
let center = NSPoint(x: size.width / 2, y: size.height - 112)
NSGradient(colors: [gray(0xFFFFFF, 0.9), gray(0xF7F7F7, 0)])!
    .draw(fromCenter: center, radius: 0, toCenter: center, radius: 230, options: [])

// Arrow: a hairline track with the metal gradient, as the progress bars in the app.
let start = center.x - 34, end = center.x + 34
let track = NSBezierPath(roundedRect: NSRect(x: start, y: center.y - 1, width: end - start, height: 2), xRadius: 1, yRadius: 1)
NSGradient(colors: [gray(0x777777, 0.35), gray(0x202020)])!.draw(in: track, angle: 0)
let head = NSBezierPath()
head.move(to: NSPoint(x: end - 9, y: center.y + 8))
head.line(to: NSPoint(x: end, y: center.y))
head.line(to: NSPoint(x: end - 9, y: center.y - 8))
head.lineWidth = 2
head.lineCapStyle = .round
head.lineJoinStyle = .round
gray(0x202020).setStroke()
head.stroke()

// Hairline and caption at the bottom.
gray(0x000000, 0.08).setFill()
NSRect(x: 28, y: 52, width: size.width - 56, height: 0.5).fill()
let caption = NSAttributedString(string: "Arraste o Mirror para Aplicativos", attributes: [
    .font: NSFont.systemFont(ofSize: 11, weight: .regular),
    .foregroundColor: gray(0x6E6E6E),
    .kern: 0.1,
])
let captionSize = caption.size()
caption.draw(at: NSPoint(x: (size.width - captionSize.width) / 2, y: 26))
let note = NSAttributedString(string: "LOCAL · OFFLINE", attributes: [
    .font: NSFont.systemFont(ofSize: 8.5, weight: .medium),
    .foregroundColor: gray(0x9A9A9A),
    .kern: 1.2,
])
note.draw(at: NSPoint(x: (size.width - note.size().width) / 2, y: 12))

try bitmap.representation(using: .tiff, properties: [.compressionMethod: NSBitmapImageRep.TIFFCompression.lzw.rawValue])!
    .write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
