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
    @State private var restored = false
    @State private var showDetail = false
    @State private var showFilters = false
    @State private var requestID = UUID()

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

    /// A rolling period changes its start date on every query. Keep the task identity stable.
    struct Selection: Hashable {
        let period: Period
        let folder: UUID?
        let query: String
        let kind: KindFilter
        let result: ResultFilter
    }

    private var criteria: Selection {
        Selection(period: period, folder: folderID, query: query, kind: kindFilter, result: resultFilter)
    }

    private var filter: ActivityFilter {
        ActivityFilter(from: period.from, folderID: folderID, fileQuery: query, kinds: kindFilter.kinds, results: resultFilter.results, limit: 2000)
    }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "Atividade", subtitle: "Histórico local de cópias, alterações e eventos do dispositivo") {
                Menu {
                    Button("Exportar histórico (CSV)…") { export(.csv) }
                    Button("Exportar histórico (TXT)…") { export(.text) }
                    Divider()
                    Button("Exportar log técnico…") { exportTech() }
                } label: { Text("Exportar") }
                    .menuStyle(.borderlessButton).menuIndicator(.visible).fixedSize()
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(MirrorPalette.surface, in: RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(MirrorPalette.line))
                Button { reload() } label: { Label { Text("Atualizar") } icon: { MirrorGlyph(.refresh, size: 13) } }
                    .buttonStyle(MirrorButtonStyle())
            }
            Hairline()
            filterBar
            Hairline()
            GeometryReader { viewport in
                ScrollViewReader { proxy in
                    list.onChange(of: entries.isEmpty) { _, empty in
                        guard !empty, !restored else { return }
                        restored = true
                        if let id = model.activityAnchor, model.activitySelection == criteria,
                           entries.contains(where: { $0.id == id }) {
                            // Leave the 28 pt pinned day header above the restored row.
                            let y = min(1, 28 / max(1, viewport.size.height - 45))
                            proxy.scrollTo(id, anchor: UnitPoint(x: 0, y: y))
                        } else {
                            model.activityAnchor = nil
                        }
                    }
                }
            }
            if selection != nil {
                Hairline()
                HStack {
                    Spacer()
                    Button("Ver detalhes…") { showDetail = true }.buttonStyle(MirrorButtonStyle())
                }.padding(.horizontal, WorkspaceLayout.inset).padding(.vertical, 12)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .sheet(isPresented: $showDetail) {
            VStack(spacing: 0) {
                detail
                Hairline()
                HStack { Spacer(); Button("Fechar") { showDetail = false }.keyboardShortcut(.cancelAction).buttonStyle(MirrorButtonStyle()) }.padding(16)
            }
            .frame(width: 480, height: 500)
            .background(MirrorPalette.canvas)
            .tint(MirrorPalette.accent)
        }
        .onChange(of: criteria) { _, _ in model.activityAnchor = nil }
        .task(id: criteria) {
            if !query.isEmpty { try? await Task.sleep(for: .milliseconds(180)) }
            if !Task.isCancelled { reload() }
        }
        .task {
            // Live refresh while visible on screen (not while the window is minimized, hidden or covered).
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                if !Task.isCancelled && model.mainWindowVisible && !loading { reload() }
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
            DisclosureGroup(isExpanded: $showFilters) {
                VStack(alignment: .leading, spacing: 8) {
                    filters
                    if folderID != nil || kindFilter != .all || resultFilter != .all {
                        Button("Limpar filtros") { folderID = nil; kindFilter = .all; resultFilter = .all }.buttonStyle(.link)
                    }
                }.padding(.top, 6)
            } label: {
                Text(folderID != nil || kindFilter != .all || resultFilter != .all ? "Filtros aplicados" : "Filtros")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .labelsHidden()
        .controlSize(.small)
        .padding(.horizontal, WorkspaceLayout.inset)
        .padding(.vertical, 10)
    }

    @ViewBuilder private var filters: some View {
                Picker("Pasta", selection: $folderID) {
                    Text("Todas as pastas").tag(UUID?.none)
                    ForEach(model.snapshot.folders) { Text($0.name).tag(UUID?.some($0.id)) }
                }
                .fixedSize()
                Picker("Operação", selection: $kindFilter) { ForEach(KindFilter.allCases) { Text($0.rawValue).tag($0) } }.fixedSize()
                Picker("Resultado", selection: $resultFilter) { ForEach(ResultFilter.allCases) { Text($0.rawValue).tag($0) } }.fixedSize()
    }

    private var list: some View {
        let groups = Dictionary(grouping: entries) { Calendar.current.startOfDay(for: $0.timestamp) }
        return List(selection: $selection) {
            ForEach(groups.keys.sorted(by: >), id: \.self) { day in
                Section {
                    ForEach(groups[day]!) { e in
                        ActivityRow(entry: e).tag(e.id).id(e.id)
                            .background(ActivityAnchor {
                                guard restored else { return }
                                model.activityAnchor = e.id
                                model.activitySelection = criteria
                            })
                            .listRowInsets(WorkspaceLayout.rowInsets)
                            .listRowSeparator(.visible)
                            .listRowSeparatorTint(MirrorPalette.line)
                            .contextMenu { Button("Ver detalhes…") { selection = e.id; showDetail = true } }
                            .onTapGesture(count: 2) { selection = e.id; showDetail = true }
                    }
                } header: {
                    Text(Fmt.day(day).uppercased())
                        .font(.system(size: 10)).tracking(0.6)
                        .foregroundStyle(MirrorPalette.dim)
                        .padding(.leading, WorkspaceLayout.inset - 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(MirrorPalette.canvas.padding(.vertical, -8))
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .overlay(alignment: .topLeading) {
            if entries.isEmpty && !loading {
                let hasFilters = !query.isEmpty || kindFilter != .all || resultFilter != .all || folderID != nil
                WorkspaceEmptyState(
                    title: hasFilters ? "Nenhum registro encontrado" : "Nenhuma atividade",
                    symbol: "clock",
                    message: hasFilters ? "Experimente outro período ou busca." : "As cópias e alterações aparecerão aqui, organizadas por dia."
                )
                .padding(.horizontal, WorkspaceLayout.inset)
                .padding(.top, WorkspaceLayout.top)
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
                    }
                    if e.durationMs != nil || e.attempts != nil || e.sourcePath != nil || e.destinationPath != nil {
                        DisclosureGroup("Dados técnicos") {
                            VStack(alignment: .leading, spacing: 8) {
                                if let s = e.sourcePath { pathBlock("Origem", s) }
                                if let d = e.destinationPath { pathBlock("Destino", d) }
                                if let d = e.durationMs { Text("Duração: \(d) ms") }
                                if let a = e.attempts { Text("Tentativas: \(a)") }
                            }
                            .font(.caption)
                            .padding(.top, 8)
                        }
                    }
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
            Text(path).font(.caption.monospaced()).textSelection(.enabled).copyPath(path).fixedSize(horizontal: false, vertical: true)
            Button("Mostrar no Finder") { Finder.reveal(path) }.buttonStyle(.link).font(.caption)
        }
    }

    private func reload() {
        #if DEBUG
        if model.service == nil { entries = model.previewActivities; return }
        #endif
        guard let store = model.service?.store else { return }
        let requested = criteria
        let f = filter
        let token = UUID()
        requestID = token
        loading = true
        Task.detached(priority: .userInitiated) {
            let rows = store.activities(f)
            await MainActor.run {
                guard requestID == token, criteria == requested else { return }
                if selection != nil && !rows.contains(where: { $0.id == selection }) { selection = nil }
                if rows != entries {
                    // Avoid animating a filter replacement or thousands of changed rows.
                    if !entries.isEmpty, !rows.isEmpty, rows.count < 200,
                       abs(rows.count - entries.count) <= 8, rows.last?.id == entries.last?.id {
                        withAnimation(Motion.page) { entries = rows }
                    } else { entries = rows }
                }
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
             type: format == .csv ? .commaSeparatedText : .plainText) { try store.export(f, format: format, to: $0) }
    }

    private func exportTech() {
        guard let store = model.service?.store else { return }
        save(name: "Mirror-log-tecnico.txt", type: .plainText) { try store.exportTechLog(to: $0) }
    }

    private func save(name: String, type: UTType, write: @escaping @Sendable (URL) throws -> Void) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        panel.allowedContentTypes = [type]
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            Task.detached(priority: .userInitiated) {
                do { try write(url) }
                catch { await MainActor.run { model.alertMessage = "Não foi possível exportar: \(error.localizedDescription)" } }
            }
        }
    }
}

private struct ActivityRow: View {
    var entry: ActivityEntry
    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(tint)
                .frame(width: 31, height: 31)
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(tint == MirrorPalette.muted ? MirrorPalette.line : tint.opacity(0.5)))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.message).font(.system(size: 12, weight: entry.result == .failed ? .semibold : .medium)).lineLimit(2)
                if let folder = entry.folderName, entry.kind != .info {
                    Text([folder, entry.size.map(Fmt.bytes)].compactMap { $0 }.joined(separator: " · "))
                        .font(.system(size: 10)).foregroundStyle(MirrorPalette.muted)
                }
            }
            Spacer(minLength: 8)
            Text(Fmt.time(entry.timestamp))
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(MirrorPalette.muted)
        }
        .padding(.vertical, 7)
    }

    /// Red for failures, amber for held deletions and waits, green for what completed well.
    private var tint: Color {
        if entry.result == .failed { return MirrorPalette.danger }
        switch entry.kind {
        case .deletionHeld: return MirrorPalette.warning
        case .syncCompleted, .issueResolved, .deviceConnected, .deletionConfirmed: return entry.result == .completed || entry.result == .info ? MirrorPalette.success : MirrorPalette.muted
        default: return MirrorPalette.muted
        }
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
}

/// Native List reuses cells in a clip view. SwiftUI geometry can remain unchanged during scrolling.
private struct ActivityAnchor: NSViewRepresentable {
    let record: () -> Void

    func makeNSView(context: Context) -> Marker { Marker() }
    func updateNSView(_ view: Marker, context: Context) { view.record = record }

    final class Marker: NSView {
        var record: (() -> Void)?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self, name: NSView.boundsDidChangeNotification, object: nil)
            guard window != nil, let clip = enclosingScrollView?.contentView else { return }
            clip.postsBoundsChangedNotifications = true
            // A large jump creates the top cell after the clip notification. Wait for its frame.
            DispatchQueue.main.async { [weak self] in self?.scrolled() }
            NotificationCenter.default.addObserver(self, selector: #selector(scrolled),
                                                   name: NSView.boundsDidChangeNotification, object: clip)
        }

        @objc private func scrolled() {
            guard let clip = enclosingScrollView?.contentView else { return }
            let rect = convert(bounds, to: clip)
            let line = clip.bounds.minY + 44
            if rect.minY <= line && rect.maxY > line { record?() }
        }
    }
}
