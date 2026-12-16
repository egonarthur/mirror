import SwiftUI

// MARK: - Identity (1.4.0): monochrome, hairlines, metal progress. Mirrors the reference concept "Essencial".

enum WorkspaceLayout {
    /// One margin for every page: header, cards and lists line up on the same edge.
    static let inset: CGFloat = 28
    /// Space between groups on a page.
    static let gap: CGFloat = 22
    /// Inner horizontal padding of card rows.
    static let rowInset: CGFloat = 16
    static let cardRadius: CGFloat = 10
    static let top: CGFloat = 22
    static let width: CGFloat = 1120
    static let section: CGFloat = 22
    static let panelInset: CGFloat = 24
    static let sidebar: CGFloat = 205
    /// A plain List already indents its rows by 8 pt; this keeps them on the page inset.
    static let rowInsets = EdgeInsets(top: 0, leading: inset - 8, bottom: 0, trailing: inset - 8)
}

enum MirrorPalette {
    static let canvas = adaptive(light: 0xFAFAFA, dark: 0x0B0B0B)
    static let surface = adaptive(light: 0xF5F5F5, dark: 0x121212)
    static let sidebar = adaptive(light: 0xF2F2F2, dark: 0x101010)
    static let hover = adaptive(light: 0xE9E9E9, dark: 0x1C1C1C)
    static let line = adaptive(light: 0xDEDEDE, dark: 0x2A2A2A)
    static let text = adaptive(light: 0x181818, dark: 0xF2F2F2)
    static let muted = adaptive(light: 0x606060, dark: 0xA0A0A0)
    static let dim = adaptive(light: 0x707070, dark: 0x858585)
    static let active = adaptive(light: 0xE4E4E4, dark: 0x252525)
    static let track = adaptive(light: 0xE3E3E3, dark: 0x262626)
    static let storageMirror = adaptive(light: 0x343434, dark: 0xE4E4E4)
    static let storageOther = adaptive(light: 0x939393, dark: 0x777777)
    static let metalStart = adaptive(light: 0x777777, dark: 0x797979)
    static let metalEnd = adaptive(light: 0x202020, dark: 0xF4F4F4)
    /// Text on a primary (inverted) button.
    static let inverse = adaptive(light: 0xFFFFFF, dark: 0x101010)
    /// Status hues, kept soft so the identity stays monochrome: green when done, amber when something needs an
    /// adjustment, red for errors. Everything else is grey.
    static let success = adaptive(light: 0x2F8A57, dark: 0x7CC99A)
    static let warning = adaptive(light: 0xA86E0F, dark: 0xE5B567)
    static let danger = adaptive(light: 0xC24133, dark: 0xEE7B6F)
    static let accent = text
    static let brand = text
    static let caution = warning

    static var metal: LinearGradient {
        LinearGradient(colors: [metalStart, metalEnd], startPoint: .leading, endPoint: .trailing)
    }

    /// Metal fill once a transfer is complete: the same sweep, ending in the soft green.
    static var metalDone: LinearGradient {
        LinearGradient(colors: [metalStart.opacity(0.8), success], startPoint: .leading, endPoint: .trailing)
    }

    private static func adaptive(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255,
                           blue: CGFloat(hex & 255) / 255, alpha: 1)
        })
    }
}

/// One-pixel rule in the identity's line color.
struct Hairline: View {
    var vertical = false
    var body: some View {
        Rectangle().fill(MirrorPalette.line)
            .frame(width: vertical ? 1 : nil, height: vertical ? nil : 1)
    }
}

// MARK: - Motion

enum Motion {
    /// Hover and small state changes.
    static let hover = Animation.easeOut(duration: 0.18)
    /// Expanding and collapsing, moving the selection: a soft spring without bounce.
    static let expand = Animation.spring(response: 0.5, dampingFraction: 0.92)
    /// Switching pages.
    static let page = Animation.easeOut(duration: 0.24)
}

/// Soft background on hover for rows that can be clicked or acted on.
struct HoverHighlight: ViewModifier {
    var enabled = true
    @State private var hover = false
    func body(content: Content) -> some View {
        content
            .background(enabled && hover ? MirrorPalette.hover.opacity(0.7) : Color.clear)
            .onHover { inside in withAnimation(Motion.hover) { hover = inside } }
    }
}

extension View {
    func hoverHighlight(_ enabled: Bool = true) -> some View { modifier(HoverHighlight(enabled: enabled)) }
}

// MARK: - Page structure

/// Page title with an optional subtitle and actions, 76 pt tall as in the reference.
struct PageHeader<Trailing: View>: View {
    var title: String
    var subtitle: String? = nil
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 22, weight: .semibold)).tracking(-0.85)
                    .accessibilityAddTraits(.isHeader)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle).font(.system(size: 12)).foregroundStyle(MirrorPalette.muted)
                }
            }
            Spacer(minLength: 8)
            HStack(spacing: 8) { trailing }
        }
        .padding(.horizontal, WorkspaceLayout.inset)
        .padding(.top, 22).padding(.bottom, 18)
    }
}

extension PageHeader where Trailing == EmptyView {
    init(title: String, subtitle: String? = nil) {
        self.init(title: title, subtitle: subtitle) { EmptyView() }
    }
}

/// Bordered 31 pt square holding a line glyph, as in the reference's list rows.
struct GlyphBox: View {
    var glyph: MirrorGlyph.Name
    var size: CGFloat = 31
    var tint: Color = MirrorPalette.muted
    var body: some View {
        MirrorGlyph(glyph, size: 16)
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(tint == MirrorPalette.muted ? MirrorPalette.line : tint.opacity(0.5)))
            .accessibilityHidden(true)
    }
}

struct WorkspaceEmptyState: View {
    let title: String
    let symbol: String
    let message: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: symbol)
                .font(.system(size: 14, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            Text(message)
                .font(.system(size: 12))
                .foregroundStyle(MirrorPalette.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension View {
    func workspaceColumn() -> some View {
        frame(maxWidth: 760, alignment: .leading)
            .padding(.horizontal, WorkspaceLayout.inset)
            .padding(.top, WorkspaceLayout.top)
            .padding(.bottom, WorkspaceLayout.inset)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Cards

/// Rounded group with an optional title above it: the page's unit of structure.
struct Card<Content: View, Trailing: View>: View {
    var title: String?
    @ViewBuilder var trailing: Trailing
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            if let title {
                HStack(alignment: .firstTextBaseline) {
                    Text(title).font(.system(size: 13, weight: .semibold)).tracking(-0.2)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 8)
                    trailing.font(.system(size: 11)).foregroundStyle(MirrorPalette.muted)
                }
                .padding(.horizontal, 2)
            }
            VStack(spacing: 0) { content }
                .background(MirrorPalette.surface, in: RoundedRectangle(cornerRadius: WorkspaceLayout.cardRadius))
                .clipShape(RoundedRectangle(cornerRadius: WorkspaceLayout.cardRadius))
                .overlay(RoundedRectangle(cornerRadius: WorkspaceLayout.cardRadius).strokeBorder(MirrorPalette.line))
        }
    }
}

extension Card where Trailing == EmptyView {
    init(title: String? = nil, @ViewBuilder content: () -> Content) {
        self.init(title: title, trailing: { EmptyView() }, content: content)
    }
}

/// Divider between rows of a card, inset from the leading edge.
struct CardDivider: View {
    var leading: CGFloat = WorkspaceLayout.rowInset
    var body: some View { Hairline().padding(.leading, leading) }
}

/// Title, explanation and a control on the right: the standard card row.
struct CardRow<Control: View>: View {
    var title: String
    var detail: String? = nil
    var mono = false
    @ViewBuilder var control: Control

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 12, weight: .medium))
                if let detail, !detail.isEmpty {
                    Text(detail).font(.system(size: 11, design: mono ? .monospaced : .default))
                        .foregroundStyle(MirrorPalette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            control
        }
        .padding(.horizontal, WorkspaceLayout.rowInset).padding(.vertical, 11)
        .frame(minHeight: 52)
        .hoverHighlight()
    }
}

extension CardRow where Control == EmptyView {
    init(title: String, detail: String? = nil, mono: Bool = false) {
        self.init(title: title, detail: detail, mono: mono) { EmptyView() }
    }
}

/// Area that opens and closes by growing its height (content measured once, clipped while moving), with the
/// content fading and settling in. Drive it with `withAnimation(Motion.expand)`.
struct Collapsible<Content: View>: View {
    var expanded: Bool
    @ViewBuilder var content: Content
    @State private var height: CGFloat = 0

    var body: some View {
        content
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            .opacity(expanded ? 1 : 0)
            .offset(y: expanded ? 0 : -8)
            .frame(height: expanded ? height : 0, alignment: .top)
            .clipped()
            .allowsHitTesting(expanded)
            .accessibilityHidden(!expanded)
    }
}

// MARK: - Controls

struct MirrorButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary }
    var kind: Kind = .secondary
    var compact = false

    func makeBody(configuration: Configuration) -> some View {
        StyledButton(configuration: configuration, kind: kind, compact: compact)
    }

    private struct StyledButton: View {
        let configuration: Configuration
        let kind: Kind
        let compact: Bool
        @Environment(\.isEnabled) private var enabled
        @State private var hover = false

        var body: some View {
            let primary = kind == .primary
            let destructive = configuration.role == .destructive
            configuration.label
                .labelStyle(GlyphLabelStyle())
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)
                .foregroundStyle(primary ? MirrorPalette.inverse : destructive ? MirrorPalette.danger : MirrorPalette.text)
                .padding(.horizontal, compact ? 8 : 11)
                .padding(.vertical, compact ? 5 : 7)
                .background(primary ? (hover ? MirrorPalette.text.opacity(0.82) : MirrorPalette.text) : (hover ? MirrorPalette.hover : MirrorPalette.surface),
                            in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(primary ? Color.clear : hover ? (destructive ? MirrorPalette.danger.opacity(0.6) : MirrorPalette.muted.opacity(0.7)) : MirrorPalette.line))
                .shadow(color: .black.opacity(hover && enabled ? 0.10 : 0), radius: 6, y: 2)
                .scaleEffect(configuration.isPressed ? 0.97 : 1)
                .opacity(enabled ? 1 : 0.45)
                .contentShape(RoundedRectangle(cornerRadius: 6))
                .onHover { inside in withAnimation(Motion.hover) { hover = enabled && inside } }
                .animation(.spring(response: 0.22, dampingFraction: 0.7), value: configuration.isPressed)
        }
    }
}

/// Primary call to action (inverted). Kept as a name for the setup and destination flows.
struct MirrorPrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        MirrorButtonStyle(kind: .primary).makeBody(configuration: configuration)
    }
}

/// Text link with a trailing arrow ("Ver pastas →"); the arrow moves a little on hover.
struct ArrowLinkStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { ArrowLink(configuration: configuration) }

    private struct ArrowLink: View {
        let configuration: Configuration
        @State private var hover = false
        var body: some View {
            HStack(spacing: 8) {
                configuration.label
                MirrorGlyph(.arrow, size: 15).offset(x: hover ? 3 : 0)
            }
            .font(.system(size: 12))
            .foregroundStyle(hover ? MirrorPalette.text : MirrorPalette.text.opacity(0.85))
            .opacity(configuration.isPressed ? 0.6 : 1)
            .contentShape(Rectangle())
            .onHover { inside in withAnimation(Motion.hover) { hover = inside } }
        }
    }
}

struct GlyphLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 7) {
            configuration.icon.font(.system(size: 12, weight: .medium))
            configuration.title
        }
    }
}

/// Pill switch of the reference: 32 × 18, inverted when on. The label is used only by VoiceOver: the row shows the text.
struct MirrorToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            Capsule()
                .fill(configuration.isOn ? MirrorPalette.text : MirrorPalette.track)
                .frame(width: 32, height: 18)
                .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                    Circle().fill(configuration.isOn ? MirrorPalette.canvas : MirrorPalette.muted)
                        .frame(width: 14, height: 14).padding(2)
                }
                .animation(.spring(response: 0.3, dampingFraction: 0.75), value: configuration.isOn)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}

// MARK: - Status markers

/// Marker of a state. Shape carries the meaning, the soft hue reinforces it: green dot when done, grey blinking
/// dot while working, hollow dot when paused or away, amber diamond when something needs an adjustment, red
/// diamond for errors.
struct StatusDot: View {
    enum Kind { case filled, success, running, outlined, attention, error }
    var kind: Kind
    var size: CGFloat = 7
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dim = false

    var body: some View {
        Group {
            switch kind {
            case .filled, .running: Circle().fill(MirrorPalette.text)
            case .success: Circle().fill(MirrorPalette.success)
            case .outlined: Circle().strokeBorder(MirrorPalette.dim, lineWidth: 1)
            case .attention:
                RoundedRectangle(cornerRadius: 1.5).fill(MirrorPalette.warning).rotationEffect(.degrees(45)).padding(0.8)
            case .error:
                RoundedRectangle(cornerRadius: 1.5).fill(MirrorPalette.danger).rotationEffect(.degrees(45)).padding(0.8)
            }
        }
        .frame(width: size, height: size)
        .opacity(kind == .running && dim ? 0.35 : 1)
        .animation(Motion.hover, value: kind)
        .onAppear { animate() }
        .onChange(of: kind) { _, _ in animate() }
        .accessibilityHidden(true)
    }

    private func animate() {
        guard kind == .running, !reduceMotion else { dim = false; return }
        withAnimation(.easeInOut(duration: 0.85).repeatForever(autoreverses: true)) { dim = true }
    }
}

// MARK: - Progress

/// Metal progress bar of the reference: gradient fill, bright end cap, light sweep while copying.
/// A nil fraction while active draws a moving segment instead of an invented percentage.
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
                        .animation(.easeOut(duration: 0.6), value: fraction)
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
            TimelineView(.animation) { context in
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
                TimelineView(.animation) { context in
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

// MARK: - Notices

/// Bordered notice with a coloured left rule: amber for adjustments, red for errors, grey for information.
struct NoticeBox<Actions: View>: View {
    enum Tone { case neutral, warning, danger, success }
    var glyph: MirrorGlyph.Name = .alert
    var tone: Tone = .warning
    var title: String
    var message: String?
    @ViewBuilder var actions: Actions

    private var color: Color {
        switch tone {
        case .neutral: return MirrorPalette.text
        case .warning: return MirrorPalette.warning
        case .danger: return MirrorPalette.danger
        case .success: return MirrorPalette.success
        }
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            MirrorGlyph(glyph, size: 17).foregroundStyle(color)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                if let message, !message.isEmpty {
                    Text(message).font(.system(size: 12)).foregroundStyle(MirrorPalette.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            HStack(spacing: 7) { actions }.buttonStyle(MirrorButtonStyle())
        }
        .padding(.horizontal, 18).padding(.vertical, 12)
        .background(RoundedRectangle(cornerRadius: 5).fill(MirrorPalette.surface)
            .overlay(RoundedRectangle(cornerRadius: 5).fill(color.opacity(tone == .neutral ? 0 : 0.06))))
        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(MirrorPalette.line))
        .overlay(alignment: .leading) {
            UnevenRoundedRectangle(topLeadingRadius: 5, bottomLeadingRadius: 5).fill(color).frame(width: 2)
        }
        .transition(.opacity.combined(with: .offset(y: -6)))
        .accessibilityElement(children: .contain)
    }
}

extension NoticeBox where Actions == EmptyView {
    init(glyph: MirrorGlyph.Name = .alert, tone: Tone = .warning, title: String, message: String?) {
        self.init(glyph: glyph, tone: tone, title: title, message: message) { EmptyView() }
    }
}
