import SwiftUI

struct MetalProgressBar: View {
    var fraction: Double?
    var height: CGFloat = 10
    var active = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 3).fill(MirrorPalette.track)
                if let fraction {
                    let fill = max(fraction > 0 ? 3 : 0, w * min(1, max(0, fraction)))
                    let done = fraction >= 0.9999
                    RoundedRectangle(cornerRadius: 3).fill(done ? MirrorPalette.metalDone : MirrorPalette.metal)
                        .frame(width: fill)
                        .overlay(alignment: .trailing) {
                            if fraction > 0 { Rectangle().fill(done ? MirrorPalette.success : MirrorPalette.text).frame(width: 2) }
                        }
                        .overlay { if active && !reduceMotion { Sweep().clipShape(RoundedRectangle(cornerRadius: 3)) } }
                        .clipShape(RoundedRectangle(cornerRadius: 3))
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.6), value: fraction)
                } else if active {
                    Indeterminate(width: w, reduceMotion: reduceMotion)
                }
            }
        }
        .frame(height: height)
        .accessibilityElement()
        .accessibilityLabel("Progresso")
        .accessibilityValue(fraction.map { "\(Int(($0 * 100).rounded(.down))) por cento" } ?? (active ? "Em andamento" : "Sem dados"))
    }

    private struct Sweep: View {
        var body: some View {
            TimelineView(.animation(minimumInterval: Motion.progressInterval)) { context in
                let t = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2.7) / 2.7
                GeometryReader { geo in
                    LinearGradient(colors: [.clear, .white.opacity(0.4), .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: geo.size.width * 0.38)
                        .offset(x: geo.size.width * (-0.45 + 1.6 * easeInOut(t)))
                }
            }
            .allowsHitTesting(false)
        }
        private func easeInOut(_ t: Double) -> Double { t < 0.5 ? 2 * t * t : 1 - pow(-2 * t + 2, 2) / 2 }
    }

    /// No known total: a segment glides across the whole track and back, so the bar never looks stuck.
    private struct Indeterminate: View {
        var width: CGFloat
        var reduceMotion: Bool
        var body: some View {
            let segment = width * 0.3
            if reduceMotion {
                RoundedRectangle(cornerRadius: 3).fill(MirrorPalette.metal).frame(width: segment)
                    .frame(maxWidth: .infinity, alignment: .center)
            } else {
                TimelineView(.animation(minimumInterval: Motion.progressInterval)) { context in
                    let cycle = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2.6) / 2.6
                    let t = cycle < 0.5 ? cycle * 2 : (1 - cycle) * 2
                    let eased = t < 0.5 ? 2 * t * t : 1 - pow(-2 * t + 2, 2) / 2
                    RoundedRectangle(cornerRadius: 3).fill(MirrorPalette.metal)
                        .frame(width: segment)
                        .offset(x: (width - segment) * eased)
                        .frame(width: width, alignment: .leading)
                }
                .frame(width: width, alignment: .leading)
                .clipShape(RoundedRectangle(cornerRadius: 3))
            }
        }
    }
}
