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
    var tint: Color {
        switch self {
        case .synced: return .green
        case .initialCopy, .syncing, .preparing: return .accentColor
        case .waitingFile, .partial: return .orange
        case .waitingDevice, .paused, .noFolders, .notConfigured: return .secondary
        case .attention: return .orange
        case .critical: return .red
        }
    }
}

extension FolderStatus {
    var tint: Color {
        switch self {
        case .synced: return .green
        case .syncing, .initialCopy, .pending: return .accentColor
        case .waitingFile, .partial: return .orange
        case .waitingDevice, .paused: return .secondary
        case .sourceUnavailable, .needsConfirmation, .attention, .awaitingAuthorization: return .orange
        }
    }
}

struct StatusSymbol: View {
    var status: OverallStatus
    var size: CGFloat = 28

    var body: some View {
        Image(systemName: status.symbol)
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(status.tint)
            .symbolRenderingMode(.hierarchical)
            .symbolEffect(.pulse, options: .repeating, isActive: status.isActive)
            .contentTransition(.symbolEffect(.replace))
            .frame(width: size * 1.3)
    }
}

struct FolderStatusBadge: View {
    var status: FolderStatus
    var body: some View {
        Label(status.title, systemImage: status.symbol)
            .font(.caption.weight(.medium))
            .foregroundStyle(status.tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(status.tint.opacity(0.12), in: Capsule())
            .labelStyle(.titleAndIcon)
    }
}

/// Storage bar with used/total.
struct CapacityBar: View {
    var used: Int64
    var total: Int64

    var fraction: Double { total > 0 ? min(1, Double(used) / Double(total)) : 0 }
    var tint: Color { fraction > 0.95 ? .red : fraction > 0.85 ? .orange : .accentColor }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary)
                    Capsule().fill(tint.gradient).frame(width: max(4, geo.size.width * fraction))
                }
            }
            .frame(height: 8)
            .animation(.easeOut(duration: 0.4), value: fraction)
            HStack {
                Text("\(Fmt.bytes(used)) usados")
                Spacer()
                Text("\(Fmt.bytes(max(0, total - used))) livres de \(Fmt.bytes(total))")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }
}

/// Device space: Mirror copies, other files, free. Mirror's share comes from the last complete passes
/// (no scans), so it is labeled as an estimate.
struct StorageBar: View {
    var storage: StorageSummary

    private func fraction(_ v: Int64) -> CGFloat { storage.capacity > 0 ? CGFloat(max(0, v)) / CGFloat(storage.capacity) : 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { geo in
                HStack(spacing: 0) {
                    Rectangle().fill(Color.accentColor.gradient).frame(width: geo.size.width * fraction(storage.managedEstimate))
                    Rectangle().fill(Color.secondary.opacity(0.45)).frame(width: geo.size.width * fraction(storage.otherEstimate))
                    Rectangle().fill(.quaternary)
                }
                .clipShape(Capsule())
            }
            .frame(height: 8)
            Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 3) {
                GridRow {
                    legend(.accentColor, "Usado pelo Mirror", "≈ \(Fmt.bytes(storage.managedEstimate))")
                    legend(.secondary.opacity(0.45), "Outros arquivos", "≈ \(Fmt.bytes(storage.otherEstimate))")
                    legend(Color.secondary.opacity(0.15), "Livre agora", "\(Fmt.bytes(storage.free)) de \(Fmt.bytes(storage.capacity))")
                }
                if storage.pendingEstimate > 0 {
                    GridRow {
                        legend(.clear, "Falta copiar", "≈ \(Fmt.bytes(storage.pendingEstimate))")
                        legend(.clear, storage.freeAfterEstimate >= 0 ? "Livre após concluir" : "Espaço insuficiente",
                               storage.freeAfterEstimate >= 0 ? "≈ \(Fmt.bytes(storage.freeAfterEstimate))" : "faltam ≈ \(Fmt.bytes(-storage.freeAfterEstimate))")
                            .foregroundStyle(storage.freeAfterEstimate >= 0 ? Color.secondary : Color.orange)
                        Color.clear.frame(height: 1)
                    }
                }
            }
            Text("Pastas no Mac: \(Fmt.bytes(storage.sourcesBytes)). Valores com ≈ são estimados a partir das sincronizações, sem varreduras extras.")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .monospacedDigit()
        .accessibilityElement(children: .combine)
    }

    private func legend(_ color: Color, _ title: String, _ value: String) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(title + ": ").foregroundStyle(.secondary) + Text(value).foregroundStyle(.primary)
        }
    }
}

/// Rounded container used across screens.
struct Card<Content: View>: View {
    var title: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let title {
                Text(title).font(.headline)
            }
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.separator.opacity(0.5)))
    }
}

struct Metric: View {
    var value: String
    var label: String
    var symbol: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(label, systemImage: symbol)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title3.weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// Banner for something that needs the user's decision.
struct AttentionBanner<Actions: View>: View {
    var symbol: String = "exclamationmark.triangle.fill"
    var title: String
    var message: String
    var tint: Color = .orange
    @ViewBuilder var actions: Actions

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.title2)
                .foregroundStyle(tint)
                .symbolRenderingMode(.hierarchical)
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.headline)
                Text(message).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack { actions }.padding(.top, 2)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(tint.opacity(0.25)))
    }
}

enum Finder {
    static func reveal(_ path: String) {
        let url = URL(fileURLWithPath: path)
        if FileManager.default.fileExists(atPath: path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            NSSound.beep()
        }
    }
    static func open(_ path: String) {
        NSWorkspace.shared.open(URL(fileURLWithPath: path))
    }
}
