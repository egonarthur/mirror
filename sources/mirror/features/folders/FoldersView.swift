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

    var body: some View {
        let folders = model.snapshot.folders
        Group {
            if folders.isEmpty {
                ContentUnavailableView {
                    Label("Adicione uma pasta de origem", systemImage: "folder.badge.plus")
                } description: {
                    Text("Adicione as pastas do Mac que devem ser espelhadas no dispositivo externo.")
                } actions: {
                    Button(model.snapshot.device?.isConnected == true ? "Adicionar pasta de origem…" : "Selecionar dispositivo…") { model.beginAddFolders() }
                        .buttonStyle(.bordered)

                }
            } else {
                List {
                    ForEach(folders) { folder in
                        FolderRow(folder: folder, issues: model.snapshot.issues.filter { $0.folderID == folder.id },
                                  onExclusions: { editingExclusions = folder }, onRemove: { removing = folder })
                    }
                }
                .listStyle(.inset(alternatesRowBackgrounds: false))
            }
        }
        .navigationTitle("Pastas")
        .toolbar {
            ToolbarItem {
                Button { model.beginAddFolders() } label: { Label("Adicionar pastas", systemImage: "plus") }
                    .help("Adicionar pastas ao espelhamento")

            }
        }
        .sheet(item: $editingExclusions) { folder in ExclusionsEditor(folder: folder) }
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
}

private struct FolderRow: View {
    @Environment(AppModel.self) private var model
    var folder: FolderSnapshot
    var issues: [MirrorCore.Issue]
    var onExclusions: () -> Void
    var onRemove: () -> Void
    @State private var expanded = false
    @State private var showDetails = false
    @State private var showFiles = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "folder.fill")
                    .font(.title2)
                    .foregroundStyle(Color.accentColor.gradient)
                    .frame(width: 30)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(folder.name).font(.headline).lineLimit(1).truncationMode(.middle)
                        if model.snapshot.device == nil && folder.status == .waitingDevice {
                            Label("Defina o destino", systemImage: "externaldrive.badge.plus")
                                .font(.caption).foregroundStyle(.secondary)
                        } else {
                            FolderStatusBadge(status: folder.status)
                        }
                    }
                    Text(route).font(.callout).foregroundStyle(.secondary).lineLimit(2).truncationMode(.middle)
                    if let detail = folder.statusDetail, folder.status != .synced {
                        Text(folder.status == .attention && folder.issueCount > 0 ? "\(folder.issueCount) \(folder.issueCount == 1 ? "item precisa" : "itens precisam") de atenção." : detail).font(.caption).foregroundStyle(folder.status.tint)
                    }
                    Button { withAnimation(.easeOut(duration: 0.15)) { showDetails.toggle() } } label: {
                        Label("Detalhes", systemImage: showDetails ? "chevron.down" : "chevron.right")
                            .font(.caption).contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless).foregroundStyle(.secondary).padding(.top, 2)
                    .accessibilityValue(showDetails ? "Expandido" : "Recolhido")
                    if showDetails {
                        VStack(alignment: .leading, spacing: 8) {
                            pathLine("laptopcomputer", Fmt.path(folder.sourcePath))
                            if let destination = folder.destinationPath { pathLine("externaldrive", destination) }
                            Text(summary).font(.caption).foregroundStyle(.secondary)
                            HStack(spacing: 14) {
                                Button(folder.exclusions.isEmpty ? "Ignorar itens…" : "Itens ignorados (\(folder.exclusions.count))…") { onExclusions() }
                                Button(showFiles ? "Ocultar arquivos da origem" : "Ver arquivos da origem") { showFiles.toggle() }
                            }.buttonStyle(.link).font(.caption)
                            if !folder.exclusions.isEmpty {
                                Text("Ignorados: " + folder.exclusions.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                            }
                            if showFiles { SourceFilesView(folder: folder) }
                        }.padding(.leading, 16).padding(.vertical, 4)
                    }
                }
                Spacer()
                actions
            }
            if !issues.isEmpty {
                DisclosureGroup(isExpanded: $expanded) {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(issues.prefix(100)) { issue in
                            HStack(alignment: .firstTextBaseline) {
                                Image(systemName: issue.needsAttention ? "exclamationmark.triangle.fill" : "clock")
                                    .foregroundStyle(issue.needsAttention ? .orange : .secondary)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(issue.relativePath.isEmpty ? folder.name : issue.relativePath)
                                        .font(.caption.weight(.medium)).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                                    Text(issueDetail(issue)).font(.caption2).foregroundStyle(.secondary)
                                }
                            }
                        }
                        if issues.count > 100 { Text("e mais \(issues.count - 100)…").font(.caption2).foregroundStyle(.secondary) }
                    }
                    .padding(.top, 4)
                } label: {
                    Text("\(issues.count) \(issues.count == 1 ? "item pendente" : "itens pendentes")").font(.caption)
                }
                .padding(.leading, 42)
            }
        }
        .padding(.vertical, 16)
        .contextMenu { menuItems }
    }

    private func pathLine(_ symbol: String, _ text: String) -> some View {
        Label(text, systemImage: symbol)
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .truncationMode(.middle)
            .textSelection(.enabled)
    }

    /// Where the copy goes and how big it is, in one line.
    private var route: String {
        guard let device = model.snapshot.device else { return "Destino a definir" }
        var parts = ["→ " + Presentation.destinationLabel(folder, volumePath: device.volume?.path) + " em " + (device.volume?.name ?? device.name)]
        if folder.initialDone { parts.append("\(Fmt.count(folder.fileCount)) arquivos · \(Fmt.bytes(folder.totalBytes))") }
        return parts.joined(separator: " · ")
    }

    private var summary: String {
        if model.snapshot.device == nil && !folder.initialDone { return "Origem adicionada. Defina o destino para iniciar a primeira cópia." }
        var parts = ["\(Fmt.count(folder.fileCount)) arquivos", Fmt.bytes(folder.totalBytes)]
        if let d = folder.lastSuccess { parts.append("última passada \(Fmt.relative(d).lowercased())") }
        return parts.joined(separator: " · ")
    }

    private func issueDetail(_ issue: MirrorCore.Issue) -> String {
        var s = issue.displayMessage
        if issue.attempts > 1 { s += " · \(issue.attempts) tentativas" }
        if let next = issue.nextRetry, next > Date() { s += " · nova tentativa \(Fmt.relative(next).lowercased())" }
        return s
    }

    private var actions: some View {
        HStack(spacing: 4) {
            if folder.status == .awaitingAuthorization {
                Button("Autorizar…") { model.changingDestination = folder }
                    .disabled(model.snapshot.device?.isConnected != true)
            }
            Button { model.setFolderPaused(folder.id, !folder.isPaused) } label: { Image(systemName: folder.isPaused ? "play.fill" : "pause.fill") }
                .help(folder.isPaused ? "Retomar o monitoramento" : "Pausar o monitoramento")
            Menu {
                menuItems
            } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
        }
        .buttonStyle(.borderless)
    }

    @ViewBuilder private var menuItems: some View {
        Button("Abrir pasta original no Finder") { Finder.open(folder.sourcePath) }
        Button("Abrir pasta espelhada no Finder") { if let d = folder.destinationPath { Finder.open(d) } }
            .disabled(model.snapshot.device?.isConnected != true || folder.destinationPath == nil)
        Divider()
        Button("Sincronizar agora") { model.syncNow(folder.id) }
            .disabled(folder.isPaused || model.snapshot.isPaused || folder.status == .awaitingAuthorization || model.snapshot.device?.isConnected != true)
        Button(folder.isPaused ? "Retomar monitoramento" : "Pausar monitoramento") { model.setFolderPaused(folder.id, !folder.isPaused) }
        Button("Itens ignorados…") { onExclusions() }
        Button(folder.status == .awaitingAuthorization ? "Autorizar neste dispositivo…" : "Alterar destino…") { model.changingDestination = folder }
            .disabled(model.snapshot.device?.isConnected != true)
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

            HStack {
                TextField("Nome ou padrão, ex.: node_modules/ ou *.tmp", text: $newPattern)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(add)
                Button("Adicionar", action: add).disabled(newPattern.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if let error { Text(error).font(.caption).foregroundStyle(.red) }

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
                    .keyboardShortcut(.defaultAction).buttonStyle(.bordered)
            }
        }
        .padding(20)
        .frame(width: 520)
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
