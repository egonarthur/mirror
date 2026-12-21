import MirrorPresentation
import SwiftUI
import MirrorCore

enum FolderPicker {
    @MainActor
    static func pick(_ completion: @escaping ([URL]) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.canCreateDirectories = false
        panel.prompt = "Adicionar origem"
        panel.message = "Escolha as pastas de origem no Mac. Você define o destino da cópia na próxima etapa."
        panel.begin { response in
            if response == .OK { completion(panel.urls) }
        }
    }
}

struct FoldersView: View {
    @Environment(AppModel.self) private var model
    @State private var editingExclusions: FolderSnapshot?
    @State private var removing: FolderSnapshot?
    @State private var browsing: FolderSnapshot?

    /// Folder whose summary is open below its row (one at a time; nil = all closed).
    private var expandedID: UUID? { model.selectedFolderID }

    var body: some View {
        let folders = model.snapshot.folders
        VStack(spacing: 0) {
            PageHeader(title: "Pastas", subtitle: "Origens no Mac e onde cada cópia fica no dispositivo") {
                Button { model.beginAddFolders() } label: {
                    Label { Text("Adicionar pasta") } icon: { MirrorGlyph(.plus, size: 13) }
                }
                .buttonStyle(MirrorButtonStyle(kind: .primary))
                .help("Adicionar pastas ao espelhamento")
            }
            if folders.isEmpty {
                emptyState
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            Card(title: "Pastas monitoradas") {
                                Text(folders.count == 1 ? "1 pasta" : "\(folders.count) pastas")
                            } content: {
                                ForEach(Array(folders.enumerated()), id: \.element.id) { index, folder in
                                    if index > 0 { CardDivider() }
                                    folderItem(folder)
                                }
                            }
                            Text("Clique em uma pasta para ver o resumo e as ações.")
                                .font(MirrorType.caption).foregroundStyle(MirrorPalette.muted)
                                .padding(.horizontal, 2)
                        }
                        .padding(.horizontal, WorkspaceLayout.inset)
                        .padding(.bottom, WorkspaceLayout.inset)
                    }
                    // Opened from elsewhere (a notice's "Ver pasta"): bring that folder into view once.
                    .onAppear { if let id = expandedID { proxy.scrollTo(id, anchor: .center) } }
                }
            }
        }
        .sheet(item: $editingExclusions) { folder in ExclusionsEditor(folder: folder) }
        .sheet(item: $browsing) { folder in SourceFilesSheet(folder: folder) }
        .confirmationDialog("Remover \(removing?.name ?? "") do monitoramento?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                            titleVisibility: .visible) {
            Button("Remover do monitoramento", role: .destructive) {
                if let f = removing { model.removeFolder(f.id) }
                removing = nil
            }
        } message: {
            Text("A cópia que já está no dispositivo será mantida em \(removing?.destinationPath ?? "seu lugar"). Nada será apagado no Mac nem no dispositivo.")
        }
    }

    private func folderItem(_ folder: FolderSnapshot) -> some View {
        let open = folder.id == expandedID
        let menu = FolderMenuItems(folder: folder, onExclusions: { editingExclusions = folder },
                                   onBrowse: { browsing = folder }, onRemove: { removing = folder })
        return VStack(spacing: 0) {
            FolderListRow(folder: folder, expanded: open) {
                withAnimation(Motion.expand) { model.selectedFolderID = open ? nil : folder.id }
            }
            .contextMenu { menu }
            Collapsible(expanded: open) {
                FolderSummary(folder: folder, issues: model.snapshot.issues.filter { $0.folderID == folder.id }, menu: menu)
            }
        }
        .background(open ? MirrorPalette.canvas.opacity(0.5) : .clear)
        .id(folder.id)
    }

    private var emptyState: some View {
        let connected = model.snapshot.device?.isConnected == true
        return VStack(alignment: .leading, spacing: 14) {
            WorkspaceEmptyState(
                title: connected ? "Adicione uma pasta de origem" : "Selecione o dispositivo externo",
                symbol: connected ? "folder.badge.plus" : "externaldrive.badge.plus",
                message: connected ? "Escolha a pasta do Mac que será espelhada." : "Escolha onde guardar as cópias para depois adicionar as pastas do Mac."
            )
            Button(connected ? "Adicionar pasta de origem…" : "Selecionar dispositivo…") { model.beginAddFolders() }
                .buttonStyle(MirrorButtonStyle())
        }
        .padding(.horizontal, WorkspaceLayout.inset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// One line per folder: name, size and destination, state. A bar only while its first copy is under way.
private struct FolderListRow: View {
    @Environment(AppModel.self) private var model
    var folder: FolderSnapshot
    var expanded: Bool
    var onSelect: () -> Void
    @State private var hover = false

    var body: some View {
        let fraction = Presentation.folderFraction(folder, storage: model.snapshot.device?.storage)
        let firstCopy = model.snapshot.device?.storage?.firstCopies[folder.id] != nil
        Button(action: onSelect) {
            HStack(alignment: .center, spacing: 12) {
                GlyphBox(glyph: .folder)
                VStack(alignment: .leading, spacing: WorkspaceLayout.labelSpacing) {
                    Text(folder.name).font(MirrorType.label).lineLimit(1).truncationMode(.middle)
                    Text(subline).font(MirrorType.caption).foregroundStyle(MirrorPalette.muted).lineLimit(1).truncationMode(.middle)
                    if firstCopy, let fraction {
                        HStack(spacing: 8) {
                            MetalProgressBar(fraction: fraction, height: 4, active: false).frame(maxWidth: 260)
                            Text("\(Int((fraction * 100).rounded(.down)))%")
                                .font(.system(size: 10, design: .monospaced)).foregroundStyle(MirrorPalette.muted)
                        }
                        .padding(.top, 4)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                FolderStatusBadge(status: folder.status, title: model.snapshot.device == nil && folder.status == .waitingDevice ? "Defina o destino" : nil)
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(hover || expanded ? MirrorPalette.text : MirrorPalette.dim)
                    .rotationEffect(.degrees(expanded ? 180 : 0))
                    .frame(width: 20, height: 20)
            }
            .padding(.horizontal, WorkspaceLayout.rowInset).padding(.vertical, 12)
            .background(hover && !expanded ? MirrorPalette.hover.opacity(0.6) : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in withAnimation(Motion.hover) { hover = inside } }
        .accessibilityValue(expanded ? "Resumo aberto" : "Resumo fechado")
        .accessibilityHint("Mostra ou oculta o resumo da pasta")
    }

    private var subline: String {
        var parts: [String] = []
        if folder.fileCount > 0 || folder.totalBytes > 0 {
            parts.append("\(Fmt.bytes(folder.totalBytes)) · \(Fmt.count(folder.fileCount)) arquivos")
        } else if let first = model.snapshot.device?.storage?.firstCopies[folder.id] {
            parts.append("≈ \(Fmt.bytes(first.total)) · primeira cópia")
        }
        if let device = model.snapshot.device, folder.destinationPath != nil {
            parts.append("→ " + Presentation.destinationLabel(folder, volumePath: device.volume?.path))
        }
        return parts.isEmpty ? "Tamanho calculado na primeira cópia" : parts.joined(separator: "   ")
    }
}

/// Short summary under an open folder: where it comes from and goes, when it last ran, what needs doing.
private struct FolderSummary: View {
    @Environment(AppModel.self) private var model
    var folder: FolderSnapshot
    var issues: [MirrorCore.Issue]
    var menu: FolderMenuItems

    var body: some View {
        let device = model.snapshot.device
        VStack(alignment: .leading, spacing: 14) {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 18, verticalSpacing: 8) {
                fact("Origem", Fmt.path(folder.sourcePath), mono: true, help: folder.sourcePath)
                fact("Destino", destination, mono: folder.destinationPath != nil, help: folder.destinationPath)
                fact("Última sincronização", folder.lastSuccess.map { Fmt.relative($0) } ?? "Ainda não concluída")
                if !folder.exclusions.isEmpty {
                    fact("Itens ignorados", folder.exclusions.joined(separator: ", "))
                }
            }
            if let detail = folder.statusDetail, folder.status != .synced {
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    StatusDot(kind: folder.status.dot, size: 6)
                    Text(detail).font(MirrorType.body).fixedSize(horizontal: false, vertical: true)
                }
            }
            if let first = device?.storage?.firstCopies[folder.id] {
                VStack(alignment: .leading, spacing: 5) {
                    MetalProgressBar(fraction: Double(first.copied) / Double(max(1, first.total)), height: 6,
                                     active: model.snapshot.progress?.folderName == folder.name)
                    Text("Primeira cópia: \(Fmt.bytes(first.copied)) de \(Fmt.bytes(first.total))")
                        .font(.system(size: 11, design: .monospaced)).foregroundStyle(MirrorPalette.muted)
                }
            }
            if !issues.isEmpty {
                PendingItems(issues: issues, startExpanded: false)
                    .padding(.horizontal, 12)
                    .background(MirrorPalette.warning.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(MirrorPalette.warning.opacity(0.35)))
            }
            HStack(spacing: 8) {
                if folder.status == .awaitingAuthorization {
                    Button("Autorizar…") { model.changingDestination = folder }
                        .buttonStyle(MirrorButtonStyle(kind: .primary, compact: true))
                        .disabled(device?.isConnected != true)
                } else {
                    Button { model.syncNow(folder.id) } label: { Label { Text("Sincronizar") } icon: { MirrorGlyph(.refresh, size: 12) } }
                        .disabled(folder.isPaused || model.snapshot.isPaused || device?.isConnected != true)
                    Button { model.changingDestination = folder } label: { Label { Text("Alterar destino") } icon: { MirrorGlyph(.folder, size: 12) } }
                        .disabled(device?.isConnected != true)
                }
                Button { model.setFolderPaused(folder.id, !folder.isPaused) } label: {
                    Label { Text(folder.isPaused ? "Retomar" : "Pausar") } icon: { MirrorGlyph(folder.isPaused ? .play : .pause, size: 12) }
                }
                Spacer(minLength: 0)
                Menu { menu } label: {
                    Label("Mais", systemImage: "ellipsis").labelStyle(.titleAndIcon)
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .font(MirrorType.body)
                .help("Abrir no Finder, arquivos da origem, itens ignorados e remover")
            }
            .buttonStyle(MirrorButtonStyle(compact: true))
        }
        .padding(.leading, WorkspaceLayout.rowInset + 31 + 12)
        .padding(.trailing, WorkspaceLayout.rowInset)
        .padding(.top, 2).padding(.bottom, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var destination: String {
        guard let device = model.snapshot.device else { return "A definir" }
        guard folder.destinationPath != nil else { return "Aguardando autorização em \(device.volume?.name ?? device.name)" }
        let place = Presentation.destinationLabel(folder, volumePath: device.volume?.path)
        return "\(device.volume?.name ?? device.name) › \(place)"
    }

    private func fact(_ title: String, _ value: String, mono: Bool = false, help: String? = nil) -> some View {
        GridRow {
            Text(title).font(MirrorType.caption).foregroundStyle(MirrorPalette.muted)
                .gridColumnAlignment(.leading)
            Text(value).font(.system(size: 12, design: mono ? .monospaced : .default))
                .lineLimit(1).truncationMode(.middle)
                .textSelection(.enabled)
                .help(help ?? value)
        }
    }
}

/// Files of the source, in a sheet (opened from the folder's menu).
private struct SourceFilesSheet: View {
    @Environment(\.dismiss) private var dismiss
    var folder: FolderSnapshot
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Arquivos de \(folder.name)").font(.system(size: 17, weight: .semibold))
            SourceFilesView(folder: folder)
            HStack { Spacer(); Button("Fechar") { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(MirrorButtonStyle()) }
        }
        .padding(WorkspaceLayout.panelInset)
        .frame(width: 520)
        .background(MirrorPalette.canvas)
        .tint(MirrorPalette.accent)
    }
}

private struct FolderMenuItems: View {
    @Environment(AppModel.self) private var model
    var folder: FolderSnapshot
    var onExclusions: () -> Void
    var onBrowse: () -> Void
    var onRemove: () -> Void

    var body: some View {
        Button("Abrir pasta original no Finder") { Finder.open(folder.sourcePath) }
        Button("Abrir pasta espelhada no Finder") { if let d = folder.destinationPath { Finder.open(d) } }
            .disabled(model.snapshot.device?.isConnected != true || folder.destinationPath == nil)
        Button("Ver arquivos da origem…") { onBrowse() }
        Divider()
        Button("Sincronizar agora") { model.syncNow(folder.id) }
            .disabled(folder.isPaused || model.snapshot.isPaused || folder.status == .awaitingAuthorization || model.snapshot.device?.isConnected != true)
        Button(folder.isPaused ? "Retomar monitoramento" : "Pausar monitoramento") { model.setFolderPaused(folder.id, !folder.isPaused) }
        Button(folder.exclusions.isEmpty ? "Ignorar itens…" : "Itens ignorados (\(folder.exclusions.count))…") { onExclusions() }
        Button(folder.status == .awaitingAuthorization ? "Autorizar neste dispositivo…" : "Alterar destino…") { model.changingDestination = folder }
            .disabled(model.snapshot.device?.isConnected != true)
        Divider()
        Button("Ver atividade") { model.section = .activity }
        Divider()
        Button("Remover do monitoramento…", role: .destructive) { onRemove() }
    }
}

private struct ExclusionsEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var folder: FolderSnapshot
    @State private var patterns: [String] = []
    @State private var newPattern = ""
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Itens ignorados em \(folder.name)").font(.title3.weight(.semibold))
            Text("Itens com estes nomes não serão copiados. Cópias que já estão no dispositivo não são apagadas.")
                .font(.callout).foregroundStyle(.secondary)

            List {
                ForEach(patterns, id: \.self) { p in
                    HStack {
                        Text(p).font(.body.monospaced())
                        Spacer()
                        Button { patterns.removeAll { $0 == p } } label: { Image(systemName: "minus.circle.fill") }
                            .buttonStyle(.borderless).foregroundStyle(.secondary)
                            .help("Remover")
                    }
                }
                if patterns.isEmpty { Text("Nenhum item ignorado. Tudo é copiado.").foregroundStyle(.secondary) }
            }
            .frame(minHeight: 140)
            .scrollContentBackground(.hidden)
            .background(MirrorPalette.surface, in: RoundedRectangle(cornerRadius: 6))

            HStack {
                TextField("Nome ou padrão, ex.: node_modules/ ou *.tmp", text: $newPattern)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(add)
                Button("Adicionar", action: add).disabled(newPattern.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if let error { Text(error).font(.caption.weight(.semibold)).foregroundStyle(MirrorPalette.danger) }

            VStack(alignment: .leading, spacing: 6) {
                Text("Sugestões").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                FlowButtons(items: ExclusionMatcher.suggestions.filter { !patterns.contains($0.pattern) }) { s in
                    patterns.append(s.pattern)
                }
            }
            Text("Termine com \"/\" para ignorar só pastas. Use \"*\" como curinga. Com \"/\" no meio, o padrão vale a partir da raiz da pasta.")
                .font(.caption).foregroundStyle(.secondary)

            HStack {
                Spacer()
                Button("Cancelar") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Salvar") { model.setExclusions(folder.id, patterns); dismiss() }
                    .keyboardShortcut(.defaultAction).buttonStyle(MirrorButtonStyle(kind: .primary))
            }
        }
        .padding(WorkspaceLayout.panelInset)
        .frame(width: 520)
        .background(MirrorPalette.canvas)
        .tint(MirrorPalette.accent)
        .onAppear { patterns = folder.exclusions }
    }

    private func add() {
        let p = newPattern.trimmingCharacters(in: .whitespaces)
        if let e = ExclusionMatcher.validate(p) { error = e; return }
        if !patterns.contains(p) { patterns.append(p) }
        newPattern = ""
        error = nil
    }
}

private struct FlowButtons: View {
    var items: [(pattern: String, label: String)]
    var onTap: ((pattern: String, label: String)) -> Void
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), alignment: .leading)], alignment: .leading, spacing: 6) {
            ForEach(items, id: \.pattern) { item in
                Button { onTap(item) } label: {
                    Label(item.pattern, systemImage: "plus").font(.caption.monospaced())
                }
                .help(item.label)
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
    }
}
