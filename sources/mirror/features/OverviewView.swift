import MirrorPresentation
import SwiftUI
import MirrorCore

struct OverviewView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let snap = model.snapshot
        PageScroll(section: .overview) {
            VStack(alignment: .leading, spacing: 0) {
                PageHeader(title: "Visão geral", subtitle: headerDetail(snap), reserveSubtitle: snap.device != nil && !snap.folders.isEmpty)
                VStack(alignment: .leading, spacing: 0) {
                    if let step = Presentation.setupStep(snap), !model.serviceUnresponsive {
                        SetupIntroduction(step: step).padding(.top, 12).padding(.bottom, 30)
                    } else if model.serviceUnresponsive {
                        NoticeBox(tone: .danger, title: "O Mirror não está respondendo",
                                  message: "O estado pode estar desatualizado. Se persistir, feche e abra o Mirror.")
                            .padding(.top, 12)
                    } else {
                        HeroPanel()
                    }
                    if snap.startupWarning != nil || snap.device?.problem == .markerMissing
                        || snap.folders.contains(where: { $0.heldDeletion != nil || $0.sourceReplaced || $0.destinationReplaced || $0.status == .awaitingAuthorization })
                        || !Presentation.changingOutsideHero(snap).isEmpty {
                        DecisionsSection().padding(.top, 15)
                    }
                    if !snap.issues.isEmpty {
                        IssuesNotice(issues: snap.issues).padding(.top, 15)
                    }
                    if !snap.folders.isEmpty || snap.device != nil {
                        OverviewSummaries().padding(.top, snap.issues.isEmpty ? 4 : 10)
                    }
                    HStack(spacing: 5) {
                        MirrorGlyph(.shield, size: 13)
                        Text("Espelhamento local, sem envio de arquivos pela internet.")
                    }
                    .font(.system(size: 10.5))
                    .foregroundStyle(MirrorPalette.muted)
                    .padding(.vertical, 14)
                }
                .padding(.horizontal, WorkspaceLayout.inset)
                .padding(.bottom, 18)
                .animation(Motion.expand, value: snap.issues.isEmpty)
                .animation(Motion.connection, value: snap.device?.isConnected)
                .animation(Motion.expand, value: snap.startupWarning != nil)
                .animation(Motion.expand, value: snap.overall)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Last sync and queued work, shown once under the page title.
private func headerDetail(_ snap: StatusSnapshot) -> String? {
    guard snap.overall.isActive || snap.progress != nil, snap.device != nil, !snap.folders.isEmpty else { return nil }
    var parts: [String] = []
    if let lastSync = snap.lastSuccessfulSync {
        parts.append("Última sincronização " + Fmt.relative(lastSync).lowercased())
    }
    if snap.pendingOperations > 0 {
        parts.append("\(Fmt.count(snap.pendingOperations)) \(snap.pendingOperations == 1 ? "alteração" : "alterações") na fila")
    }
    return parts.isEmpty ? nil : parts.joined(separator: " · ")
}

// MARK: - Summaries

private struct OverviewSummaries: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let snap = model.snapshot
        VStack(spacing: 0) {
            if !snap.folders.isEmpty {
                let done = snap.folders.filter { $0.status == .synced }.count
                let detail = snap.folders.count == 1 ? snap.folders[0].status.title : "\(done) de \(snap.folders.count) pastas sincronizadas"
                summary(glyph: .folder,
                        title: snap.folders.count == 1 ? "1 pasta monitorada" : "\(snap.folders.count) pastas monitoradas",
                        detail: snap.isPaused ? "Monitoramento pausado" : detail,
                        link: "Ver pastas") { model.section = .folders }
            }
            if let device = snap.device {
                summary(glyph: .drive, title: device.volume?.name ?? device.name,
                        detail: deviceDetail(device, snap), link: "Ver dispositivo") { model.section = .devices }
            }
        }
    }

    private func deviceDetail(_ d: DeviceSnapshot, _ snap: StatusSnapshot) -> String {
        guard d.isConnected, let v = d.volume else { return Presentation.connectionLabel(snap) }
        return "\(Fmt.bytes(v.availableCapacity)) disponíveis · \(v.fileSystemDescription)"
    }

    private func summary(glyph: MirrorGlyph.Name, title: String, detail: String, link: String, action: @escaping () -> Void) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                MirrorGlyph(glyph, size: IconSize.summary).foregroundStyle(MirrorPalette.muted)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(MirrorType.heading).lineLimit(1).truncationMode(.middle)
                    Text(detail).font(MirrorType.caption).foregroundStyle(MirrorPalette.muted).lineLimit(1)
                }
                Spacer(minLength: 8)
                Button(link, action: action).buttonStyle(ArrowLinkStyle())
            }
            .padding(.vertical, 19).padding(.horizontal, 8)
            .contentShape(Rectangle())
            .onTapGesture(perform: action)
            .hoverHighlight()
            .clipShape(RoundedRectangle(cornerRadius: 5))
            .padding(.horizontal, -8)
            Hairline()
        }
    }
}

// MARK: - Setup

private struct SetupIntroduction: View {
    @Environment(AppModel.self) private var model
    var step: Presentation.SetupStep

    var body: some View {
        let choosingSource = step == .source
        VStack(alignment: .leading, spacing: 20) {
            if model.snapshot.device == nil && model.snapshot.folders.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    MirrorMark(height: 54)
                    Text("Espelhe pastas do Mac em um dispositivo externo, automaticamente e sem internet.")
                        .font(.system(size: 13)).foregroundStyle(MirrorPalette.muted)
                }
                .padding(.bottom, 6)
            }
            SetupSteps(current: choosingSource ? 2 : 1)
            VStack(alignment: .leading, spacing: 5) {
                Text(choosingSource ? "Escolha a pasta de origem" : "Escolha o dispositivo")
                    .font(.system(size: 25, weight: .semibold)).tracking(-0.8)
                    .accessibilityAddTraits(.isHeader)
                Text(choosingSource ? "As alterações e exclusões feitas no Mac também serão aplicadas ao dispositivo."
                                    : "Conecte o USB, SSD ou HD que vai receber as cópias. Ele não será formatado.")
                    .font(MirrorType.body).foregroundStyle(MirrorPalette.muted)
            }
            if choosingSource {
                if let device = model.snapshot.device {
                    HStack(spacing: 8) {
                        MirrorGlyph(.drive, size: IconSize.row)
                        Text(device.volume?.name ?? device.name).font(.system(size: 12, weight: .medium))
                        StatusDot(kind: .success, size: 6)
                    }
                }
                Button { model.beginAddFolders() } label: {
                    Label { Text("Escolher pasta…") } icon: { MirrorGlyph(.folder, size: IconSize.inline) }
                }
                .buttonStyle(MirrorButtonStyle(kind: .primary))
            } else {
                DeviceSelectionList().frame(maxWidth: 640)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Decisions and pending items

/// Decisions only the user can make: held deletions, replaced source, missing mirror area, device setup. Also a
/// folder held by continuous changes while others sync, which the hero does not show then.
private struct DecisionsSection: View {
    @Environment(AppModel.self) private var model
    @State private var replacedToConfirm: FolderSnapshot?

    var body: some View {
        let snap = model.snapshot
        VStack(alignment: .leading, spacing: 10) {
            if let warning = snap.startupWarning {
                NoticeBox(glyph: .shield, tone: .neutral, title: "Aviso", message: warning)
            }
            if snap.device?.problem == .markerMissing {
                NoticeBox(tone: .danger, title: "Pasta do espelho não encontrada", message: "Recrie a pasta para voltar a copiar.") {
                    Button("Recriar pasta") { model.recreateMirror() }
                }
            }
            ForEach(snap.folders) { folder in
                if let held = folder.heldDeletion {
                    NoticeBox(title: "Revisar exclusões em \(folder.name)",
                              message: "A próxima cópia removeria \(Fmt.count(held.count)) itens do espelho."
                                + (held.examples.isEmpty ? "" : " Exemplos: " + held.examples.prefix(3).joined(separator: ", "))) {
                        Button("Manter cópias e pausar") { model.keepCopies(folder.id) }
                        Button("Confirmar exclusões", role: .destructive) { model.confirmDeletions(folder.id) }
                    }
                }
                if folder.destinationReplaced {
                    NoticeBox(title: "Revisar destino de \(folder.name)", message: "A pasta de destino foi substituída. As cópias estão protegidas.") {
                        Button("Alterar destino…") { model.changingDestination = folder }
                        Button("Usar mesmo assim…") { replacedToConfirm = folder }
                    }
                }
                if folder.sourceReplaced {
                    NoticeBox(title: "Revisar origem de \(folder.name)", message: "A pasta de origem foi substituída: \(Fmt.path(folder.sourcePath))") {
                        Button("Usar esta pasta") { model.confirmSource(folder.id) }
                    }
                }
            }
            let changing = Presentation.changingOutsideHero(snap)
            if !changing.isEmpty {
                NoticeBox(glyph: .clock, tone: .neutral,
                          title: changing.count == 1 ? "\(changing[0].name) está em alteração contínua" : "\(changing.count) pastas em alteração contínua",
                          message: changing.count == 1 ? changing[0].statusDetail
                                                       : "Elas não estão sendo sincronizadas agora e serão sincronizadas quando as alterações pararem.")
            }
            let awaiting = snap.folders.filter { $0.status == .awaitingAuthorization }
            if !awaiting.isEmpty {
                NoticeBox(glyph: .shield,
                          title: awaiting.count == 1 ? "\(awaiting[0].name) aguarda autorização" : "\(awaiting.count) pastas aguardam autorização",
                          message: "Nada é copiado para este dispositivo antes da sua autorização.") {
                    if awaiting.count == 1 {
                        Button("Autorizar…") { model.changingDestination = awaiting[0] }
                            .disabled(snap.device?.isConnected != true)
                    } else {
                        Button("Ver pastas") { model.section = .folders }
                    }
                }
            }
        }
        .confirmationDialog("Autorizar o Mirror a gerenciar \(replacedToConfirm?.destinationPath ?? "esta pasta")?",
                            isPresented: Binding(get: { replacedToConfirm != nil }, set: { if !$0 { replacedToConfirm = nil } }),
                            titleVisibility: .visible) {
            Button("Gerenciar esta pasta") {
                if let f = replacedToConfirm { model.useDestinationAnyway(f.id) }
                replacedToConfirm = nil
            }
        } message: {
            Text("A pasta passará a ser o espelho de \(replacedToConfirm?.name ?? "") e será mantida igual à origem. Os arquivos dela que não existem na origem poderão ser excluídos, mas nenhuma exclusão acontecerá sem a sua confirmação. Se quiser preservar esses arquivos, escolha \"Alterar destino…\" e use uma subpasta exclusiva.")
        }
    }
}

/// One notice for every pending item: the first one named, the rest in the folder's details.
private struct IssuesNotice: View {
    @Environment(AppModel.self) private var model
    var issues: [MirrorCore.Issue]

    var body: some View {
        let attention = issues.filter(\.needsAttention)
        let first = attention.first ?? issues[0]
        let name = first.relativePath.isEmpty ? model.folderName(first.folderID) : (first.relativePath as NSString).lastPathComponent
        let title = issues.count == 1 ? "\(name) — \(first.displayMessage.lowercasedFirst)"
            : attention.isEmpty ? "\(issues.count) itens aguardam nova tentativa"
            : "\(attention.count) \(attention.count == 1 ? "item precisa" : "itens precisam") de atenção"
        let folders = Set(issues.map(\.folderID))
        NoticeBox(glyph: attention.isEmpty ? .clock : .alert, tone: attention.isEmpty ? .neutral : .warning, title: title,
                  message: folders.count == 1 ? "Confira a pasta \(model.folderName(first.folderID)) para ver os detalhes."
                                              : "Confira as pastas para ver os detalhes.") {
            Button { model.revealFolder = first.folderID; model.selectedFolderID = first.folderID; model.section = .folders } label: {
                HStack(spacing: 6) { Text(folders.count == 1 ? "Ver pasta" : "Ver pastas"); MirrorGlyph(.arrow, size: 13) }
            }
        }
    }
}

extension String {
    var lowercasedFirst: String { prefix(1).lowercased() + dropFirst() }
}

/// Pending items of one folder, each with what can be done about it.
struct PendingItems: View {
    @Environment(AppModel.self) private var model
    var issues: [MirrorCore.Issue]
    var startExpanded: Bool? = nil
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { withAnimation(Motion.expand) { expanded.toggle() } } label: {
                HStack(spacing: 8) {
                    MirrorGlyph(issues.contains(where: \.needsAttention) ? .alert : .clock, size: IconSize.inline)
                        .foregroundStyle(issues.contains(where: \.needsAttention) ? MirrorPalette.warning : MirrorPalette.muted)
                    Text(issues.count == 1 ? "1 item pendente" : "\(Fmt.count(issues.count)) itens pendentes")
                        .font(.system(size: 12, weight: .semibold))
                    Spacer()
                    Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(MirrorPalette.muted)
                        .rotationEffect(.degrees(expanded ? 180 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.vertical, 10)
            .accessibilityValue(expanded ? "Expandido" : "Recolhido")
            if expanded {
                ForEach(issues.prefix(100)) { issue in
                    Hairline()
                    IssueRow(issue: issue)
                }
                .transition(.opacity.combined(with: .offset(y: -6)))
                if issues.count > 100 {
                    Text("Mais \(issues.count - 100) itens").font(MirrorType.caption).foregroundStyle(MirrorPalette.muted).padding(.vertical, 8)
                }
            }
        }
        .onAppear { expanded = startExpanded ?? (issues.count <= 3) }
    }
}

private struct IssueRow: View {
    @Environment(AppModel.self) private var model
    var issue: MirrorCore.Issue

    var body: some View {
        let folder = model.snapshot.folders.first { $0.id == issue.folderID }
        let name = issue.relativePath.isEmpty ? model.folderName(issue.folderID) : (issue.relativePath as NSString).lastPathComponent
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(name).font(.system(size: 12, weight: issue.needsAttention ? .semibold : .medium)).lineLimit(1).truncationMode(.middle)
                Spacer()
                Text(issue.needsAttention ? "Atenção" : "Nova tentativa")
                    .font(.system(size: 10, weight: issue.needsAttention ? .semibold : .regular))
                    .foregroundStyle(issue.needsAttention ? MirrorPalette.warning : MirrorPalette.muted)
            }
            Text(issue.displayMessage).font(MirrorType.caption).foregroundStyle(MirrorPalette.muted).fixedSize(horizontal: false, vertical: true)
            if let retry = issue.nextRetry, retry > Date() {
                Text("Nova tentativa \(Fmt.relative(retry).lowercased())").font(MirrorType.caption).foregroundStyle(MirrorPalette.muted)
            }
            HStack(spacing: 14) {
                if let folder {
                    Button("Mostrar origem no Finder") { Finder.reveal(folder.sourcePath) }
                    if issue.nextRetry != nil {
                        Button("Tentar novamente") { model.syncNow(folder.id) }
                            .disabled(model.snapshot.device?.isConnected != true || model.snapshot.isPaused
                                      || folder.isPaused || folder.status == .awaitingAuthorization)
                    }
                }
                Spacer()
                Image(systemName: "info.circle").foregroundStyle(MirrorPalette.dim)
                    .help((issue.relativePath.isEmpty ? "" : issue.relativePath + "\n") + "Código \(issue.errno) · \(issue.attempts) tentativas")
            }
            .buttonStyle(.link)
            .font(MirrorType.caption)
            .padding(.top, 2)
        }
        .padding(.vertical, 10)
    }
}
