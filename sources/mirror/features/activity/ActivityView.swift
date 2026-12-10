import SwiftUI
import UniformTypeIdentifiers
import MirrorCore

struct ActivityView: View {
    @Environment(AppModel.self) private var model
    @State private var entries: [ActivityEntry] = []
    @State private var selection: ActivityEntry.ID?
    @State private var period: Period = .week
    @State private var folderID: UUID?
    @State private var query = ""
    @State private var kindFilter: KindFilter = .all
    @State private var resultFilter: ResultFilter = .all
    @State private var loading = false

    enum Period: String, CaseIterable, Identifiable {
        case today = "Hoje", week = "7 dias", month = "30 dias", all = "Tudo"
        var id: String { rawValue }
        var from: Date? {
            switch self {
            case .today: return Calendar.current.startOfDay(for: Date())
            case .week: return Date().addingTimeInterval(-7 * 86400)
            case .month: return Date().addingTimeInterval(-30 * 86400)
            case .all: return nil
            }
        }
    }

    enum KindFilter: String, CaseIterable, Identifiable {
        case all = "Todas as operações", copies = "Cópias e atualizações", deletions = "Exclusões", moves = "Movimentações e renomeações", device = "Dispositivo", problems = "Problemas"
        var id: String { rawValue }
        var kinds: Set<ActivityKind>? {
            switch self {
            case .all: return nil
            case .copies: return [.copied, .updated, .dirCreated, .metadata]
            case .deletions: return [.deleted, .dirDeleted, .deletionHeld, .deletionConfirmed]
            case .moves: return [.moved, .renamed]
            case .device: return [.deviceConnected, .deviceDisconnected, .syncResumed]
            case .problems: return [.failed, .waiting, .issueResolved, .deletionHeld, .integrity]
            }
        }
    }

    enum ResultFilter: String, CaseIterable, Identifiable {
        case all = "Todos os resultados", completed = "Concluídas", failed = "Malsucedidas", interrupted = "Interrompidas", started = "Iniciadas"
        var id: String { rawValue }
        var results: Set<ActivityResult>? {
            switch self {
            case .all: return nil
            case .completed: return [.completed]
            case .failed: return [.failed]
            case .interrupted: return [.interrupted]
            case .started: return [.started]
            }
        }
    }

    private var filter: ActivityFilter {
        ActivityFilter(from: period.from, folderID: folderID, fileQuery: query, kinds: kindFilter.kinds, results: resultFilter.results, limit: 2000)
    }

    var body: some View {
        VStack(spacing: 0) {
            filterBar
            Divider()
            HStack(spacing: 0) {
                list.frame(maxWidth: .infinity, maxHeight: .infinity)
                Divider()
                detail.frame(width: 300).frame(maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle("Atividade")
        .toolbar {
            ToolbarItem {
                Menu {
                    Button("Exportar histórico (CSV)…") { export(.csv) }
                    Button("Exportar histórico (TXT)…") { export(.text) }
                    Divider()
                    Button("Exportar log técnico…") { exportTech() }
                } label: { Label("Exportar", systemImage: "square.and.arrow.up") }
            }
            ToolbarItem {
                Button { reload() } label: { Label("Atualizar", systemImage: "arrow.clockwise") }
            }
        }
        .task(id: filter) { reload() }
        .task {
            // Live refresh while visible on screen (not while the window is minimized, hidden or covered).
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                if model.interfaceVisible { reload() }
            }
        }
    }

    private var filterBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Picker("Período", selection: $period) { ForEach(Period.allCases) { Text($0.rawValue).tag($0) } }
                    .pickerStyle(.segmented).fixedSize()
                Spacer()
                TextField("Buscar arquivo", text: $query).textFieldStyle(.roundedBorder).frame(maxWidth: 220)
            }
            HStack(spacing: 10) {
                Picker("Pasta", selection: $folderID) {
                    Text("Todas as pastas").tag(UUID?.none)
                    ForEach(model.snapshot.folders) { Text($0.name).tag(UUID?.some($0.id)) }
                }
                .fixedSize()
                Picker("Operação", selection: $kindFilter) { ForEach(KindFilter.allCases) { Text($0.rawValue).tag($0) } }.fixedSize()
                Picker("Resultado", selection: $resultFilter) { ForEach(ResultFilter.allCases) { Text($0.rawValue).tag($0) } }.fixedSize()
                Spacer()
            }
        }
        .labelsHidden()
        .controlSize(.small)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var list: some View {
        let groups = Dictionary(grouping: entries) { Calendar.current.startOfDay(for: $0.timestamp) }
        return List(selection: $selection) {
            ForEach(groups.keys.sorted(by: >), id: \.self) { day in
                Section(Fmt.day(day)) {
                    ForEach(groups[day]!) { e in ActivityRow(entry: e).tag(e.id) }
                }
            }
        }
        .overlay {
            if entries.isEmpty && !loading {
                ContentUnavailableView("Nenhuma atividade", systemImage: "clock", description: Text("As operações realizadas aparecerão aqui."))
            }
        }
    }

    @ViewBuilder private var detail: some View {
        if let e = entries.first(where: { $0.id == selection }) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(e.message).font(.headline).fixedSize(horizontal: false, vertical: true)
                    Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
                        row("Data e hora", Fmt.dateTime(e.timestamp))
                        row("Operação", e.kind.label)
                        row("Resultado", e.result.label)
                        if let f = e.folderName { row("Pasta", f) }
                        if let n = e.fileName, !n.isEmpty { row("Arquivo", n) }
                        if let s = e.size { row("Tamanho", Fmt.bytes(s)) }
                        if let d = e.durationMs { row("Duração", d < 1000 ? "\(d) ms" : String(format: "%.1f s", Double(d) / 1000)) }
                        if let a = e.attempts { row("Tentativas", "\(a)") }
                    }
                    if let s = e.sourcePath { pathBlock("Origem", s) }
                    if let d = e.destinationPath { pathBlock("Destino", d) }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            ContentUnavailableView("Selecione um registro", systemImage: "sidebar.right", description: Text("Os detalhes aparecem aqui."))
        }
    }

    private func row(_ k: String, _ v: String) -> some View {
        GridRow {
            Text(k).foregroundStyle(.secondary)
            Text(v).textSelection(.enabled)
        }
        .font(.callout)
    }

    private func pathBlock(_ title: String, _ path: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(path).font(.caption.monospaced()).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            Button("Mostrar no Finder") { Finder.reveal(path) }.buttonStyle(.link).font(.caption)
        }
    }

    private func reload() {
        guard let store = model.service?.store else { return }
        let f = filter
        loading = true
        Task.detached(priority: .userInitiated) {
            let rows = store.activities(f)
            await MainActor.run {
                if rows != entries { entries = rows }
                loading = false
            }
        }
    }

    private func export(_ format: MirrorStore.ExportFormat) {
        guard let store = model.service?.store else { return }
        var all = filter
        all.limit = 1_000_000
        let f = all
        save(name: format == .csv ? "Mirror-historico.csv" : "Mirror-historico.txt",
             type: format == .csv ? .commaSeparatedText : .plainText) { store.export(f, format: format) }
    }

    private func exportTech() {
        guard let store = model.service?.store else { return }
        save(name: "Mirror-log-tecnico.txt", type: .plainText) { store.exportTechLog() }
    }

    private func save(name: String, type: UTType, content: @escaping @Sendable () -> String) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        panel.allowedContentTypes = [type]
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            Task.detached(priority: .userInitiated) {
                do { try content().write(to: url, atomically: true, encoding: .utf8) }
                catch { await MainActor.run { model.alertMessage = "Não foi possível exportar: \(error.localizedDescription)" } }
            }
        }
    }
}

private struct ActivityRow: View {
    var entry: ActivityEntry
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(Fmt.time(entry.timestamp))
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 44, alignment: .leading)
            Image(systemName: symbol).foregroundStyle(tint).frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.message).lineLimit(2)
                if let folder = entry.folderName, entry.kind != .info {
                    Text(folder).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 2)
    }

    private var symbol: String {
        switch entry.kind {
        case .copied: return "doc.badge.plus"
        case .updated: return "arrow.triangle.2.circlepath"
        case .deleted, .dirDeleted: return "trash"
        case .moved: return "arrow.right.doc.on.clipboard"
        case .renamed: return "pencil"
        case .dirCreated: return "folder.badge.plus"
        case .metadata: return "slider.horizontal.3"
        case .deviceConnected: return "externaldrive.badge.checkmark"
        case .deviceDisconnected: return "externaldrive.badge.xmark"
        case .syncStarted: return "play.circle"
        case .syncCompleted: return "checkmark.circle"
        case .syncResumed: return "arrow.clockwise.circle"
        case .waiting: return "clock"
        case .failed: return "exclamationmark.triangle"
        case .issueResolved: return "checkmark.seal"
        case .deletionHeld: return "hand.raised"
        case .deletionConfirmed: return "checkmark.shield"
        case .integrity: return "checkmark.shield"
        case .info: return "info.circle"
        }
    }

    private var tint: Color {
        switch entry.result {
        case .failed: return .orange
        case .interrupted: return .yellow
        case .started: return .accentColor
        default:
            switch entry.kind {
            case .deleted, .dirDeleted: return .secondary
            case .issueResolved, .syncCompleted, .deviceConnected: return .green
            case .deletionHeld, .waiting: return .orange
            default: return .accentColor
            }
        }
    }
}
