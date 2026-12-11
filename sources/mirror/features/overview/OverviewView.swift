import MirrorPresentation
import SwiftUI
import MirrorCore

struct OverviewView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let snap = model.snapshot
        ScrollView {
            VStack(alignment: .leading, spacing: WorkspaceLayout.section) {
                if let step = Presentation.setupStep(snap), !model.serviceUnresponsive {
                    SetupIntroduction(step: step)
                } else if !model.serviceUnresponsive {
                    StatusHeader(snapshot: snap, detail: headerDetail(snap))
                } else {
                    WorkspaceHeading(title: "Visão geral")
                }
                if model.serviceUnresponsive || snap.startupWarning != nil
                    || snap.device?.problem == .markerMissing || snap.folders.contains(where: { $0.heldDeletion != nil || $0.sourceReplaced || $0.destinationReplaced || $0.status == .awaitingAuthorization }) {
                    DecisionsSection()
                }
                // What needs attention comes before everything else that is merely informative.
                if !snap.issues.isEmpty {
                    PendingItems(issues: snap.issues)
                }
                if !model.serviceUnresponsive, let progress = snap.progress { ProgressCard(progress: progress) }
                if snap.device != nil && !snap.folders.isEmpty {
                    Divider()
                    OverviewSection(title: "Dispositivo", action: "Gerenciar") { model.section = .devices } content: {
                        DeviceCard(compact: true)
                    }
                }
                if !snap.folders.isEmpty {
                    Divider()
                    OverviewSection(title: "Suas pastas", action: "Gerenciar") { model.section = .folders } content: {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(snap.folders.prefix(5)) { folder in
                                OverviewFolderRow(folder: folder, device: snap.device)
                                if folder.id != snap.folders.prefix(5).last?.id { Divider().padding(.leading, 34) }
                            }
                            if snap.folders.count > 5 {
                                Button("Mais \(snap.folders.count - 5) pastas") { model.section = .folders }
                                    .buttonStyle(.link).font(.caption).padding(.top, 8)
                            }
                        }
                    }
                }
            }
            .workspaceColumn()
        }
        .toolbar {
            ToolbarItemGroup {
                Button { model.togglePause() } label: {
                    Label(snap.isPaused ? "Retomar" : "Pausar", systemImage: snap.isPaused ? "play.fill" : "pause.fill")
                }
                .help(snap.isPaused ? "Retomar a sincronização" : "Pausar a sincronização")
                .disabled(snap.device == nil || snap.folders.isEmpty)
                Button { model.syncNow() } label: { Label("Sincronizar agora", systemImage: "arrow.triangle.2.circlepath") }
                    .help("Verificar todas as pastas agora")
                    .disabled(!Presentation.canSync(snap))
            }
        }
    }
}

private struct SetupIntroduction: View {
    @Environment(AppModel.self) private var model
    var step: Presentation.SetupStep

    var body: some View {
        let choosingSource = step == .source
        VStack(alignment: .leading, spacing: 20) {
            SetupSteps(current: choosingSource ? 2 : 1)
            Text(choosingSource ? "Escolha a pasta de origem" : "Escolha o dispositivo")
                .font(.largeTitle.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            if choosingSource {
                if let device = model.snapshot.device {
                    Label(device.volume?.name ?? device.name, systemImage: "externaldrive.badge.checkmark")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(MirrorPalette.brand)
                }
                Button("Escolher pasta…") { model.beginAddFolders() }
                    .buttonStyle(MirrorPrimaryButtonStyle())
                    .controlSize(.large)
            } else {
                DeviceSelectionList()
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Last sync and queued work, shown once under the status instead of as separate metrics.
private func headerDetail(_ snap: StatusSnapshot) -> String? {
    guard snap.device != nil, !snap.folders.isEmpty else { return nil }
    var parts: [String] = []
    if let lastSync = snap.lastSuccessfulSync {
        parts.append("Última sincronização: " + Fmt.relative(lastSync).lowercased())
    }
    if snap.pendingOperations > 0 {
        parts.append("\(Fmt.count(snap.pendingOperations)) \(snap.pendingOperations == 1 ? "alteração" : "alterações") na fila")
    }
    return parts.isEmpty ? nil : parts.joined(separator: " · ")
}

/// Titled block with one navigation link, used for the device and the folders.
private struct OverviewSection<Content: View>: View {
    var title: String
    var action: String
    var onAction: () -> Void
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.headline)
                Spacer()
                Button(action, action: onAction).buttonStyle(.link)
            }
            content
        }
    }
}

private struct OverviewFolderRow: View {
    var folder: FolderSnapshot
    var device: DeviceSnapshot?

    var body: some View {
        let undecided = device == nil && folder.status == .waitingDevice
        HStack(spacing: 12) {
            Image(systemName: "folder").font(.title3).foregroundStyle(.secondary).frame(width: 22)
            VStack(alignment: .leading, spacing: 3) {
                Text(folder.name).font(.body.weight(.medium)).lineLimit(1).truncationMode(.middle)
                Text(undecided ? "Destino a definir" : "→ " + Presentation.destinationLabel(folder, volumePath: device?.volume?.path))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 8)
            Image(systemName: undecided ? "externaldrive.badge.plus" : folder.status.symbol)
                .foregroundStyle(undecided ? Color.secondary : folder.status.tint)
                .help(undecided ? "Defina o destino" : folder.status.title)
        }
        .padding(.vertical, 9)
        .accessibilityElement(children: .combine)
        .accessibilityValue(undecided ? "Defina o destino" : folder.status.title)
    }
}

private struct StatusHeader: View {
    var snapshot: StatusSnapshot
    var detail: String?
    var body: some View {
        VStack(spacing: 10) {
            Group {
                if snapshot.overall == .synced {
                    Image(systemName: "checkmark")
                        .font(.system(size: 25, weight: .medium))
                        .foregroundStyle(snapshot.overall.tint)
                } else {
                    StatusSymbol(status: snapshot.overall, size: 26)
                }
            }
                .frame(width: 54, height: 54)
                .background(snapshot.overall.tint.opacity(0.10), in: Circle())
                .accessibilityHidden(true)
            Text(Presentation.statusTitle(snapshot))
                .font(.largeTitle.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
                .contentTransition(.opacity)
            if let subtitle = Presentation.statusSubtitle(snapshot) {
                Text(subtitle)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let detail {
                Text(detail).font(.callout).foregroundStyle(.secondary).monospacedDigit()
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }
}

/// Decisions only the user can make: held deletions, replaced source, missing mirror area, device setup.
private struct DecisionsSection: View {
    @Environment(AppModel.self) private var model
    @State private var replacedToConfirm: FolderSnapshot?

    var body: some View {
        let snap = model.snapshot
        VStack(alignment: .leading, spacing: 12) {
            if model.serviceUnresponsive {
                AttentionBanner(title: "O Mirror não está respondendo",
                                message: "O estado pode estar desatualizado. Se persistir, feche e abra o Mirror.") { EmptyView() }
            }
            if let warning = snap.startupWarning {
                AttentionBanner(symbol: "info.circle.fill", title: "Aviso", message: warning, tint: .secondary) { EmptyView() }
            }
            if snap.device?.problem == .markerMissing {
                AttentionBanner(title: "Pasta do espelho não encontrada",
                                message: "Recrie a pasta para voltar a copiar.") {
                    Button("Recriar pasta") { model.recreateMirror() }.buttonStyle(.bordered)
                }
            }
            ForEach(snap.folders) { folder in
                if let held = folder.heldDeletion {
                    DisclosureGroup {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("A próxima cópia removeria \(Fmt.count(held.count)) itens do espelho.")
                            if !held.examples.isEmpty {
                                Text(held.examples.prefix(3).joined(separator: ", ")).foregroundStyle(.secondary)
                            }
                            HStack {
                                Button("Manter cópias e pausar") { model.keepCopies(folder.id) }
                                Button("Confirmar exclusões", role: .destructive) { model.confirmDeletions(folder.id) }
                            }
                        }
                        .font(.callout)
                        .padding(.vertical, 8)
                    } label: {
                        Label("Revisar exclusões em \(folder.name)", systemImage: "exclamationmark.triangle")
                            .font(.headline)
                    }
                }
                if folder.destinationReplaced {
                    DisclosureGroup("Revisar destino de \(folder.name)") {
                        Text("A pasta de destino foi substituída. As cópias estão protegidas.")
                            .foregroundStyle(.secondary)
                        HStack {
                            Button("Alterar destino…") { model.changingDestination = folder }
                            Button("Usar esta pasta mesmo assim…") { replacedToConfirm = folder }
                        }
                        .padding(.top, 4)
                    }
                }
                if folder.sourceReplaced {
                    DisclosureGroup("Revisar origem de \(folder.name)") {
                        Text("A pasta de origem foi substituída.")
                            .foregroundStyle(.secondary)
                        Text(Fmt.path(folder.sourcePath)).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                        Button("Usar esta pasta") { model.confirmSource(folder.id) }
                    }
                }
            }
            let awaiting = snap.folders.filter { $0.status == .awaitingAuthorization }
            if !awaiting.isEmpty {
                DisclosureGroup(awaiting.count == 1 ? "1 pasta aguarda autorização" : "\(awaiting.count) pastas aguardam autorização") {
                    ForEach(awaiting) { folder in
                        HStack {
                            Text(folder.name).lineLimit(1)
                            Spacer()
                            Button("Autorizar…") { model.changingDestination = folder }
                                .disabled(snap.device?.isConnected != true)
                        }
                        .padding(.vertical, 3)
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

private struct ProgressCard: View {
    var progress: ProgressSnapshot
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let fraction = progress.currentItemFraction {
                ProgressView("Arquivo atual", value: fraction)
            } else {
                ProgressView(phaseTitle).progressViewStyle(.linear)
            }
            DisclosureGroup("Detalhes da transferência") {
                VStack(alignment: .leading, spacing: 4) {
                    if let item = progress.currentItem { Text(item).lineLimit(2) }
                    if progress.itemsDone > 0 {
                        Text("\(Fmt.count(progress.itemsDone)) itens · \(Fmt.bytes(progress.bytesDone))")
                    }
                    if let folder = progress.folderName { Text(folder) }
                }
                .foregroundStyle(.secondary)
                .padding(.top, 4)
            }
            .font(.callout)
        }
    }

    private var phaseTitle: String {
        let folder = progress.folderName.map { " — \($0)" } ?? ""
        switch progress.phase {
        case .scanning: return "Verificando alterações" + folder
        case .copying: return "Copiando" + folder
        case .deleting: return "Atualizando o espelho" + folder
        case .finishing: return "Concluindo" + folder
        case .auditing: return "Verificando integridade" + folder
        case .idle: return "Preparando" + folder
        }
    }
}

struct DeviceCard: View {
    @Environment(AppModel.self) private var model
    var compact = false

    var body: some View {
        if let device = model.snapshot.device {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .center) {
                    Image(systemName: device.isConnected ? "externaldrive.fill" : "externaldrive.badge.xmark")
                        .font(.title)
                        .foregroundStyle(device.isConnected ? Color.accentColor : .secondary)
                        .frame(width: 36)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(device.volume?.name ?? device.name).font(.headline)
                        Text(subtitle(device)).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if !compact || device.problem != nil {
                        Text(Presentation.connectionLabel(model.snapshot))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(device.problem == nil ? Color.secondary : Color.orange)
                    }
                }
                if device.isConnected {
                    if compact {
                        DisclosureGroup("Armazenamento") { storage(device).padding(.top, 6) }
                            .font(.callout)
                    } else {
                        storage(device)
                    }
                }
            }
        }
    }

    @ViewBuilder private func storage(_ device: DeviceSnapshot) -> some View {
        if let summary = device.storage {
            StorageBar(storage: summary)
        } else if let volume = device.volume {
            CapacityBar(used: volume.usedCapacity, total: volume.totalCapacity)
        }
    }

    private func subtitle(_ d: DeviceSnapshot) -> String {
        guard let v = d.volume else { return "Aguardando conexão" }
        return [Fmt.bytes(v.totalCapacity), v.isReadOnly ? "Somente leitura" : nil].compactMap { $0 }.joined(separator: " · ")
    }
}

struct PendingItems: View {
    @Environment(AppModel.self) private var model
    var issues: [MirrorCore.Issue]

    var body: some View {
        DisclosureGroup(issues.count == 1 ? "1 item pendente" : "\(issues.count) itens pendentes") {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(issues.prefix(100)) { issue in
                    let folder = model.snapshot.folders.first { $0.id == issue.folderID }
                    let name = issue.relativePath.isEmpty ? model.folderName(issue.folderID) : (issue.relativePath as NSString).lastPathComponent
                    DisclosureGroup {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(issue.displayMessage).foregroundStyle(.secondary)
                            if let retry = issue.nextRetry, retry > Date() {
                                Text("Nova tentativa \(Fmt.relative(retry).lowercased())").foregroundStyle(.secondary)
                            }
                            if let folder {
                                Button("Mostrar origem no Finder") { Finder.reveal(folder.sourcePath) }
                                    .buttonStyle(.link)
                                if issue.nextRetry != nil {
                                    Button("Tentar novamente") { model.syncNow(folder.id) }
                                        .buttonStyle(.link)
                                        .disabled(model.snapshot.device?.isConnected != true || model.snapshot.isPaused
                                                  || folder.isPaused || folder.status == .awaitingAuthorization)
                                }
                            }
                            DisclosureGroup("Dados técnicos") {
                                if !issue.relativePath.isEmpty { Text(issue.relativePath).textSelection(.enabled) }
                                Text("Código \(issue.errno) · \(issue.attempts) tentativas")
                            }
                        }
                        .font(.caption)
                        .padding(.vertical, 4)
                    } label: {
                        Label(name, systemImage: issue.needsAttention ? "exclamationmark.triangle" : "clock")
                            .lineLimit(1)
                    }
                }
                if issues.count > 100 {
                    Text("Mais \(issues.count - 100) itens").foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 6)
        }
        .font(.callout)
    }
}
