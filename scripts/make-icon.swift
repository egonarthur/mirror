// Usage: swift scripts/make-icon.swift <output-dir>
import AppKit

let artwork = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().appendingPathComponent("sources/mirror/resources/AppIcon.png")
let data = try Data(contentsOf: artwork)
// The original RGB artwork has a black matte around the rounded tile.
guard let source = NSBitmapImageRep(data: data)?.cgImage,
      source.width == source.height,
      let icon = source.copy(maskingColorComponents: [0, 5, 0, 5, 0, 5]) else {
    fatalError("Imagem inválida em \(artwork.path)")
}

let output = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? ".")
let iconset = output.appendingPathComponent("AppIcon.iconset")
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let px = size * scale
        let context = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8,
                                bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.interpolationQuality = .high
        // Preserve the equally dark shadows inside the tile.
        let bounds = CGRect(x: 0, y: 0, width: px, height: px)
        context.draw(icon, in: bounds)
        context.clip(to: bounds.insetBy(dx: bounds.width * 0.14, dy: bounds.height * 0.14))
        context.draw(source, in: bounds)
        let bitmap = NSBitmapImageRep(cgImage: context.makeImage()!)
        let filename = "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"
        try bitmap.representation(using: .png, properties: [:])!.write(to: iconset.appendingPathComponent(filename))
    }
}
print(iconset.path)
