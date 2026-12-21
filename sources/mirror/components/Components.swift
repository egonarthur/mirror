import MirrorPresentation
import SwiftUI
import MirrorCore

enum Fmt {
    static let locale = Locale(identifier: "pt_BR")

    static func bytes(_ n: Int64) -> String {
        let f = ByteCountFormatter()
        f.countStyle = .file
        return f.string(fromByteCount: n)
    }

    static func count(_ n: Int) -> String {
        let f = NumberFormatter()
        f.locale = locale
        f.numberStyle = .decimal
        return f.string(from: NSNumber(value: n)) ?? "\(n)"
    }

    static func relative(_ date: Date?) -> String {
        guard let date else { return "Nunca" }
        if Date().timeIntervalSince(date) < 45 { return "Agora mesmo" }
        let f = RelativeDateTimeFormatter()
        f.locale = locale
        f.unitsStyle = .full
        return f.localizedString(for: date, relativeTo: Date())
    }

    static func time(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(locale))
    }

    static func dateTime(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .abbreviated, time: .standard).locale(locale))
    }

    static func day(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) { return "Hoje" }
        if Calendar.current.isDateInYesterday(date) { return "Ontem" }
        return date.formatted(Date.FormatStyle(date: .complete, time: .omitted).locale(locale))
    }

    /// Path with the home folder shown as "~".
    static func path(_ p: String) -> String {
        let home = NSHomeDirectory()
        return p.hasPrefix(home) ? "~" + p.dropFirst(home.count) : p
    }
}

extension OverallStatus {
    /// Soft status hues: green when done, amber for adjustments, red for errors; the rest stays grey.
    var tint: Color {
        switch self {
        case .synced: return MirrorPalette.success
        case .attention: return MirrorPalette.warning
        case .critical: return MirrorPalette.danger
        case .waitingDevice, .paused, .noFolders, .notConfigured, .partial, .waitingFile, .changing: return MirrorPalette.muted
        default: return MirrorPalette.text
        }
    }

    var dot: StatusDot.Kind {
        switch self {
        case .initialCopy, .syncing, .preparing: return .running
        case .synced: return .success
        case .attention: return .attention
        case .critical: return .error
        case .waitingDevice, .paused, .noFolders, .notConfigured, .partial, .waitingFile, .changing: return .outlined
        }
    }
}

extension FolderStatus {
    var tint: Color {
        switch self {
        case .synced: return MirrorPalette.success
        case .sourceUnavailable, .needsConfirmation, .attention, .awaitingAuthorization: return MirrorPalette.warning
        case .waitingFile, .partial, .waitingDevice, .paused, .changing: return MirrorPalette.muted
        default: return MirrorPalette.text
        }
    }

    var dot: StatusDot.Kind {
        switch self {
        case .syncing, .initialCopy, .pending: return .running
        case .synced: return .success
        case .sourceUnavailable, .needsConfirmation, .attention, .awaitingAuthorization: return .attention
        case .waitingFile, .partial, .waitingDevice, .paused, .changing: return .outlined
        }
    }

    var needsUser: Bool { [.attention, .needsConfirmation, .sourceUnavailable, .awaitingAuthorization].contains(self) }
}

/// Folder state as text with its marker; needing the user's action is set in semibold.
struct FolderStatusBadge: View {
    var status: FolderStatus
    var title: String? = nil
    var body: some View {
        HStack(spacing: 6) {
            StatusDot(kind: status.dot, size: 6)
            Text(title ?? status.title)
        }
        .font(.system(size: 11, weight: status.needsUser ? .semibold : .regular))
        .foregroundStyle(status.needsUser ? MirrorPalette.warning : MirrorPalette.muted)
        .animation(Motion.hover, value: status)
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }
}

/// Storage bar with used/total.
struct CapacityBar: View {
    var used: Int64
    var total: Int64

    var fraction: Double { total > 0 ? min(1, Double(used) / Double(total)) : 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 2).fill(MirrorPalette.track)
                    RoundedRectangle(cornerRadius: 2).fill(MirrorPalette.storageMirror).frame(width: geo.size.width * fraction)
                }
            }
            .frame(height: 5)
            .animation(.easeOut(duration: 0.4), value: fraction)
            HStack {
                Text("\(Fmt.bytes(used)) usados")
                Spacer()
                Text("\(Fmt.bytes(max(0, total - used))) livres de \(Fmt.bytes(total))")
            }
            .font(MirrorType.caption)
            .foregroundStyle(MirrorPalette.muted)
            .monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }
}

/// Device space: Mirror copies, other files, free. Mirror's share comes from the last complete passes
/// (no scans), so it is labeled as an estimate.
struct StorageBar: View {
    var storage: StorageSummary

    var body: some View {
        let fractions = Presentation.storageFractions(capacity: storage.capacity, managed: storage.managedEstimate, other: storage.otherEstimate)
        VStack(alignment: .leading, spacing: 12) {
            GeometryReader { geo in
                HStack(spacing: 2) {
                    if fractions.mirror > 0 { Rectangle().fill(MirrorPalette.storageMirror).frame(width: max(2, geo.size.width * fractions.mirror)) }
                    if fractions.other > 0 { Rectangle().fill(MirrorPalette.storageOther).frame(width: max(2, geo.size.width * fractions.other)) }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity)
                .background(MirrorPalette.track)
                .clipShape(RoundedRectangle(cornerRadius: 2))
            }.frame(height: 7)
            .animation(Motion.connection, value: fractions.mirror)
            .animation(Motion.connection, value: fractions.other)
            HStack(spacing: WorkspaceLayout.rowSpacing) {
                legend(MirrorPalette.storageMirror, "Mirror · ≈ \(Fmt.bytes(storage.managedEstimate))")
                legend(MirrorPalette.storageOther, "Outros · ≈ \(Fmt.bytes(storage.otherEstimate))")
                legend(nil, "Livre · \(Fmt.bytes(storage.free))")
            }
            if storage.pendingEstimate > 0 {
                Text("Falta copiar ≈ \(Fmt.bytes(storage.pendingEstimate)) · " + (storage.freeAfterEstimate >= 0
                    ? "livre ao concluir ≈ \(Fmt.bytes(storage.freeAfterEstimate))"
                    : "faltam ≈ \(Fmt.bytes(-storage.freeAfterEstimate)) de espaço"))
                    .fontWeight(storage.freeAfterEstimate >= 0 ? .regular : .semibold)
                    .foregroundStyle(storage.freeAfterEstimate >= 0 ? MirrorPalette.muted : MirrorPalette.danger)
            }
        }
        .font(.system(size: 10)).monospacedDigit()
        .foregroundStyle(MirrorPalette.muted)
        .accessibilityElement(children: .combine)
        .help("Valores com ≈ são estimados a partir das últimas sincronizações, sem nova varredura. Pastas no Mac: \(Fmt.bytes(storage.sourcesBytes)).")
    }

    private func legend(_ color: Color?, _ title: String) -> some View {
        HStack(spacing: 5) {
            if let color { Rectangle().fill(color).frame(width: 7, height: 7) }
            else { Rectangle().fill(MirrorPalette.track).overlay(Rectangle().strokeBorder(MirrorPalette.dim)).frame(width: 7, height: 7) }
            Text(title).lineLimit(1)
        }
    }
}

enum Finder {
    static func reveal(_ path: String) {
        let url = URL(fileURLWithPath: path)
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
    static func open(_ path: String) {
        NSWorkspace.shared.open(URL(fileURLWithPath: path))
    }
    /// Opens Disk Utility. The Mirror itself never formats a device (1.6.1).
    static func openDiskUtility() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.DiskUtility") else { NSSound.beep(); return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }
}

struct SyncRequestIcon: View {
    @Environment(AppModel.self) private var model
    var size: CGFloat
    var folderID: UUID?
    @State private var turns = 0

    var body: some View {
        MirrorGlyph(.refresh, size: size)
            .rotationEffect(.degrees(360 * Double(turns)))
            .animation(.easeInOut(duration: 0.44), value: turns)
            .onChange(of: model.syncRequest) { _, _ in
                if folderID == model.syncTarget { turns += 1 }
            }
    }
}

extension View {
    @ViewBuilder func copyPath(_ path: String?) -> some View {
        if let path { modifier(CopyPath(path: path)) } else { self }
    }
}

/// Keep the full path out of the layout and only touch the pasteboard on request.
private struct CopyPath: ViewModifier {
    let path: String
    @State private var receipt: UUID?

    func body(content: Content) -> some View {
        content
            .contextMenu {
                Button("Copiar caminho") {
                    let pasteboard = NSPasteboard.general
                    pasteboard.clearContents()
                    if pasteboard.setString(path, forType: .string) { receipt = UUID() }
                    else { NSSound.beep() }
                }
            }
            .opacity(receipt == nil ? 1 : 0)
            .overlay(alignment: .leading) {
                if receipt != nil {
                    Label("Copiado", systemImage: "checkmark").font(MirrorType.caption)
                        .foregroundStyle(MirrorPalette.success).allowsHitTesting(false)
                }
            }
            .animation(Motion.hover, value: receipt)
            .task(id: receipt) {
                guard receipt != nil else { return }
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                receipt = nil
            }
    }
}
