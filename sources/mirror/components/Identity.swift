import SwiftUI

/// Line glyphs of the identity, drawn on a 24-unit grid with a 1.65 stroke (same geometry as the reference).
/// SF Symbols remain in menus, dialogs and dense technical lists.
struct MirrorGlyph: View {
    enum Name: String, CaseIterable {
        case overview, folder, drive, mac, clock, settings, pause, play, refresh, check, file, video, arrow, shield, sun, alert, plus
    }

    var name: Name
    var size: CGFloat
    var lineWidth: CGFloat = 1.65

    init(_ name: Name, size: CGFloat = 17, lineWidth: CGFloat = 1.65) {
        self.name = name
        self.size = size
        self.lineWidth = lineWidth
    }

    var body: some View {
        let scale = size / 24
        ZStack {
            GlyphPath(name: name, filled: false)
                .stroke(style: StrokeStyle(lineWidth: lineWidth * scale, lineCap: .round, lineJoin: .round))
            GlyphPath(name: name, filled: true).fill()
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

private struct GlyphPath: Shape {
    var name: MirrorGlyph.Name
    var filled: Bool

    func path(in rect: CGRect) -> Path {
        let k = min(rect.width, rect.height) / 24
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * k, y: rect.minY + y * k) }
        func r(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect { CGRect(x: rect.minX + x * k, y: rect.minY + y * k, width: w * k, height: h * k) }
        var path = Path()
        func line(_ pts: [(CGFloat, CGFloat)], close: Bool = false) {
            path.move(to: p(pts[0].0, pts[0].1))
            for pt in pts.dropFirst() { path.addLine(to: p(pt.0, pt.1)) }
            if close { path.closeSubpath() }
        }
        func dot(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat) {
            path.addEllipse(in: r(x - radius, y - radius, radius * 2, radius * 2))
        }
        if filled {
            switch name {
            case .settings: dot(9, 6, 2); dot(15, 12, 2); dot(9, 18, 2)
            case .alert: dot(12, 17.2, 1.05)
            case .drive: dot(9.05, 19, 1.0)
            default: break
            }
            return path
        }
        switch name {
        case .overview:
            path.addRoundedRect(in: r(3, 3, 18, 18), cornerSize: CGSize(width: 3 * k, height: 3 * k))
            line([(3, 10), (21, 10)]); line([(10, 10), (10, 21)])
        case .folder:
            path.move(to: p(3, 6))
            path.addQuadCurve(to: p(5, 4), control: p(3, 4))
            path.addLine(to: p(10, 4)); path.addLine(to: p(12, 7)); path.addLine(to: p(19, 7))
            path.addQuadCurve(to: p(21, 9), control: p(21, 7))
            path.addLine(to: p(21, 18))
            path.addQuadCurve(to: p(19, 20), control: p(21, 20))
            path.addLine(to: p(5, 20))
            path.addQuadCurve(to: p(3, 18), control: p(3, 20))
            path.closeSubpath()
        case .drive:
            path.addRoundedRect(in: r(5, 2, 14, 20), cornerSize: CGSize(width: 3 * k, height: 3 * k))
            line([(5, 16), (19, 16)]); line([(13, 19), (16, 19)])
        case .mac:
            path.addRoundedRect(in: r(3, 4, 18, 13), cornerSize: CGSize(width: 2 * k, height: 2 * k))
            line([(1, 20), (23, 20), (21, 17), (3, 17)], close: true)
        case .clock:
            path.addEllipse(in: r(3, 3, 18, 18))
            line([(12, 7), (12, 12), (15, 14)])
        case .settings:
            line([(4, 6), (20, 6)]); line([(4, 12), (20, 12)]); line([(4, 18), (20, 18)])
        case .pause:
            line([(9, 5), (9, 19)]); line([(15, 5), (15, 19)])
        case .play:
            line([(8, 5), (20, 12), (8, 19)], close: true)
        case .refresh:
            path.addArc(center: p(12, 12), radius: 8 * k, startAngle: .degrees(-14), endAngle: .degrees(45), clockwise: true)
            line([(20, 4), (20, 10), (14, 10)])
        case .check:
            line([(5, 12), (9, 16), (19, 6)])
        case .file:
            path.move(to: p(13, 3)); path.addLine(to: p(6, 3))
            path.addQuadCurve(to: p(4, 5), control: p(4, 3))
            path.addLine(to: p(4, 19))
            path.addQuadCurve(to: p(6, 21), control: p(4, 21))
            path.addLine(to: p(18, 21))
            path.addQuadCurve(to: p(20, 19), control: p(20, 21))
            path.addLine(to: p(20, 10)); path.closeSubpath()
            line([(13, 3), (13, 10), (20, 10)])
        case .video:
            path.addRoundedRect(in: r(3, 4, 18, 16), cornerSize: CGSize(width: 3 * k, height: 3 * k))
            line([(10, 8), (16, 12), (10, 16)], close: true)
        case .arrow:
            line([(5, 12), (19, 12)]); line([(14, 7), (19, 12), (14, 17)])
        case .shield:
            path.move(to: p(12, 3)); path.addLine(to: p(20, 6)); path.addLine(to: p(20, 12))
            path.addCurve(to: p(12, 21), control1: p(20, 17), control2: p(12, 21))
            path.addCurve(to: p(4, 12), control1: p(12, 21), control2: p(4, 17))
            path.addLine(to: p(4, 6)); path.closeSubpath()
            line([(9, 12), (11, 14), (15, 10)])
        case .sun:
            path.addEllipse(in: r(8, 8, 8, 8))
            for (a, b) in [((12, 2), (12, 4)), ((12, 20), (12, 22)), ((2, 12), (4, 12)), ((20, 12), (22, 12)),
                           ((5, 5), (7, 7)), ((17, 17), (19, 19)), ((5, 19), (7, 17)), ((17, 7), (19, 5))] as [((CGFloat, CGFloat), (CGFloat, CGFloat))] {
                line([a, b])
            }
        case .alert:
            line([(12, 3), (22, 21), (2, 21)], close: true)
            line([(12, 9), (12, 13)])
        case .plus:
            line([(12, 5), (12, 19)]); line([(5, 12), (19, 12)])
        }
        return path
    }
}

// MARK: - Logo mark

/// The Mirror mark: two glass bands crossing in an X over a dimmer horizontal bow, joined by a light at the center.
/// Geometry shared with scripts/make-icon.swift (1000 × 770 design space).
enum MarkGeometry {
    static let size = CGSize(width: 1000, height: 770)
    static let bands: [[CGPoint]] = [
        [CGPoint(x: 190, y: 75), CGPoint(x: 800, y: 495), CGPoint(x: 800, y: 690), CGPoint(x: 190, y: 270)],
        [CGPoint(x: 800, y: 75), CGPoint(x: 800, y: 270), CGPoint(x: 190, y: 690), CGPoint(x: 190, y: 495)],
    ]
    static let bows: [[CGPoint]] = [
        [CGPoint(x: 70, y: 245), CGPoint(x: 540, y: 395), CGPoint(x: 70, y: 545)],
        [CGPoint(x: 930, y: 245), CGPoint(x: 930, y: 545), CGPoint(x: 450, y: 395)],
    ]
    static let center = CGPoint(x: 495, y: 383)

    /// Polygon with rounded corners, in a rect that keeps the design's aspect ratio.
    static func path(_ points: [CGPoint], radius: CGFloat, in rect: CGRect) -> Path {
        let k = min(rect.width / size.width, rect.height / size.height)
        let ox = rect.midX - size.width * k / 2, oy = rect.midY - size.height * k / 2
        let pts = points.map { CGPoint(x: ox + $0.x * k, y: oy + $0.y * k) }
        var path = Path()
        let n = pts.count
        let start = CGPoint(x: (pts[n - 1].x + pts[0].x) / 2, y: (pts[n - 1].y + pts[0].y) / 2)
        path.move(to: start)
        for i in 0..<n {
            path.addArc(tangent1End: pts[i], tangent2End: pts[(i + 1) % n], radius: radius * k)
        }
        path.closeSubpath()
        return path
    }
}

private struct MarkShape: Shape {
    var polygons: [[CGPoint]]
    var radius: CGFloat
    func path(in rect: CGRect) -> Path {
        var p = Path()
        for poly in polygons { p.addPath(MarkGeometry.path(poly, radius: radius, in: rect)) }
        return p
    }
}

struct MirrorMark: View {
    var height: CGFloat = 22
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let width = height * MarkGeometry.size.width / MarkGeometry.size.height
        let stroke = max(1, height * 0.055)
        let ink = MirrorPalette.text
        ZStack {
            ForEach(0..<2, id: \.self) { i in
                MarkShape(polygons: [MarkGeometry.bows[i]], radius: 26).fill(ink.opacity(scheme == .dark ? 0.08 : 0.06))
                MarkShape(polygons: [MarkGeometry.bows[i]], radius: 26).stroke(ink.opacity(0.38), style: StrokeStyle(lineWidth: stroke, lineJoin: .round))
            }
            ForEach(0..<2, id: \.self) { i in
                MarkShape(polygons: [MarkGeometry.bands[i]], radius: 30).fill(MirrorPalette.canvas.opacity(0.55))
                MarkShape(polygons: [MarkGeometry.bands[i]], radius: 30).stroke(ink, style: StrokeStyle(lineWidth: stroke, lineJoin: .round))
            }
            RadialGradient(colors: [ink.opacity(0.55), .clear], center: .center, startRadius: 0, endRadius: height * 0.32)
                .frame(width: height * 0.7, height: height * 0.5)
                .offset(x: width * (MarkGeometry.center.x / MarkGeometry.size.width - 0.5),
                        y: height * (MarkGeometry.center.y / MarkGeometry.size.height - 0.5))
                .blendMode(scheme == .dark ? .plusLighter : .normal)
        }
        .frame(width: width, height: height)
        .accessibilityHidden(true)
    }
}

/// Mark and wordmark, as in the logo.
struct MirrorLogo: View {
    var height: CGFloat = 22
    var body: some View {
        HStack(spacing: height * 0.42) {
            MirrorMark(height: height)
            Text("mirror")
                .font(.system(size: height * 1.25, weight: .medium))
                .tracking(-height * 0.035)
                .foregroundStyle(MirrorPalette.text)
        }
        .accessibilityElement()
        .accessibilityLabel("Mirror")
    }
}
