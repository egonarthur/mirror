import MirrorPresentation
import SwiftUI
import MirrorCore

struct OverviewView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let snap = model.snapshot
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                if let step = Presentation.setupStep(snap), !model.serviceUnresponsive {
                    SetupIntroduction(step: step)
                } else {
                    StatusHeader(snapshot: snap, detail: headerDetail(snap)).padding(.top, 12)
                }
                if model.serviceUnresponsive || snap.startupWarning != nil
                    || snap.device?.problem == .markerMissing || snap.folders.contains(where: { $0.heldDeletion != nil || $0.sourceReplaced || $0.destinationReplaced || $0.status == .awaitingAuthorization }) {
                    DecisionsSection()
                }
                // What needs attention comes before everything else that is merely informative.
                if !model.activeIssues.isEmpty { IssuesCard(issues: model.activeIssues) }
                if let progress = snap.progress { ProgressCard(progress: progress) }
                if snap.device != nil && !snap.folders.isEmpty {
                    OverviewSection(title: "Dispositivo", action: "Gerenciar") { model.section = .devices } content: {
                        DeviceCard()
                    }
                }
                if !snap.folders.isEmpty {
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
            .padding(28)
            .frame(maxWidth: 820)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Visão geral")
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
        VStack(alignment: .leading, spacing: 22) {
            SetupSteps(current: choosingSource ? 2 : 1)
            Image(systemName: choosingSource ? "folder.badge.plus" : "externaldrive.badge.plus")
                .font(.system(size: 38, weight: .light)).foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 8) {
                Text(Presentation.statusTitle(model.snapshot)).font(.title.weight(.semibold))
                Text(Presentation.statusMessage(model.snapshot)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if choosingSource {
                if let device = model.snapshot.device { Label(device.volume?.name ?? device.name, systemImage: "checkmark.circle").font(.callout).foregroundStyle(.secondary) }
                Button("Adicionar pasta de origem…") { model.beginAddFolders() }.controlSize(.large)
                Text("Na próxima etapa, escolha uma pasta nova ou a raiz do dispositivo.").font(.caption).foregroundStyle(.secondary)
            } else {
                DeviceSelectionList()
            }
        }.padding(.vertical, 16)
    }
}

/// Last sync and queued work, shown once under the status instead of as separate metrics.
private func headerDetail(_ snap: StatusSnapshot) -> String? {
    guard snap.device != nil, !snap.folders.isEmpty else { return nil }
    var parts = ["Última sincronização: " + Fmt.relative(snap.lastSuccessfulSync).lowercased()]
    if snap.pendingOperations > 0 {
        parts.append("\(Fmt.count(snap.pendingOperations)) \(snap.pendingOperations == 1 ? "alteração" : "alterações") na fila")
    }
    return parts.joined(separator: " · ")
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
        HStack(spacing: 16) {
            StatusSymbol(status: snapshot.overall, size: 34)
            VStack(alignment: .leading, spacing: 4) {
                Text(snapshot.title)
                    .font(.title.weight(.semibold))
                    .contentTransition(.opacity)
                Text(snapshot.message)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let detail {
                    Text(detail).font(.caption).foregroundStyle(.tertiary).monospacedDigit().padding(.top, 2)
                }
            }
            Spacer()
        }
        .accessibilityElement(children: .combine)
    }
}

/// Decisions only the user can make: held deletions, replaced source, missing mirror area, device setup.
private struct DecisionsSection: View {
    @Environment(AppModel.self) private var model
    @State private var replacedToConfirm: FolderSnapshot?

    var body: some View {
        let snap = model.snapshot
        VStack(spacing: 12) {
            if model.serviceUnresponsive {
                AttentionBanner(title: "O Mirror não está respondendo",
                                message: "O estado exibido pode estar desatualizado. Isso costuma indicar um dispositivo travado. Se persistir, desconecte o dispositivo com segurança ou feche e abra o Mirror.") { EmptyView() }
            }
            if let warning = snap.startupWarning {
                AttentionBanner(symbol: "info.circle.fill", title: "Aviso", message: warning, tint: .secondary) { EmptyView() }
            }
            if snap.device?.problem == .markerMissing {
                AttentionBanner(title: "Pasta do espelho não encontrada",
                                message: "O dispositivo foi reconhecido, mas a pasta \"Mirror\" não existe mais nele. Nada foi apagado no Mac. Deseja criá-la novamente e copiar tudo?") {
                    Button("Criar novamente") { model.recreateMirror() }.buttonStyle(.bordered)
                }
            }
            ForEach(snap.folders.filter { $0.heldDeletion != nil }) { f in
                AttentionBanner(title: "Confirme as exclusões em \(f.name)",
                                message: "\(Fmt.count(f.heldDeletion!.count)) itens deixariam de existir no espelho, uma quantidade fora do comum. Isso acontece quando muitos arquivos são apagados ou movidos para fora da pasta. Exemplos: \(f.heldDeletion!.examples.prefix(3).joined(separator: ", ")).") {
                    Button("Confirmar exclusões", role: .destructive) { model.confirmDeletions(f.id) }
                    Button("Manter cópias e pausar") { model.keepCopies(f.id) }
                }
            }
            let awaiting = snap.folders.filter { $0.status == .awaitingAuthorization }
            if !awaiting.isEmpty {
                AttentionBanner(symbol: "lock.circle", title: "Autorize as pastas em \(snap.device?.volume?.name ?? snap.device?.name ?? "este dispositivo")",
                                message: "\(awaiting.map(\.name).joined(separator: ", ")) ainda não \(awaiting.count == 1 ? "foi autorizada" : "foram autorizadas") neste dispositivo. Nada é copiado para ele até você escolher onde cada cópia fica.") {
                    ForEach(awaiting.prefix(3)) { f in
                        Button("Autorizar \(f.name)…") { model.changingDestination = f }
                    }
                }
            }
            ForEach(snap.folders.filter(\.destinationReplaced)) { f in
                AttentionBanner(title: "A pasta de destino de \(f.name) mudou",
                                message: "\(f.destinationPath ?? "A pasta de destino") contém arquivos que não foram copiados pelo Mirror: ela foi substituída ou apagada e recriada fora do app. Por segurança, nada foi alterado nela.") {
                    Button("Usar esta pasta mesmo assim…") { replacedToConfirm = f }
                    Button("Alterar destino…") { model.changingDestination = f }
                }
            }
            ForEach(snap.folders.filter(\.sourceReplaced)) { f in
                AttentionBanner(title: "A pasta \(f.name) foi substituída",
                                message: "Existe agora outra pasta em \(Fmt.path(f.sourcePath)). Por segurança, nada foi sincronizado. Se esta é a pasta certa, confirme.") {
                    Button("Usar esta pasta") { model.confirmSource(f.id) }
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
        Card {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(phaseTitle).font(.headline)
                    Spacer()
                    if progress.itemsDone > 0 {
                        Text("\(Fmt.count(progress.itemsDone)) itens · \(Fmt.bytes(progress.bytesDone))")
                            .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    }
                }
                if let item = progress.currentItem {
                    Text(item).font(.callout).lineLimit(1).truncationMode(.middle)
                }
                if let f = progress.currentItemFraction {
                    ProgressView(value: f)
                    Text("Arquivo atual · \(Int(min(1, max(0, f)) * 100))% copiado").font(.caption).foregroundStyle(.secondary)
                } else {
                    ProgressView().progressViewStyle(.linear)
                }
            }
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
                    Text(Presentation.connectionLabel(model.snapshot))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(device.isConnected ? .green : .secondary)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background((device.isConnected ? Color.green : Color.secondary).opacity(0.12), in: Capsule())
                }
                if let s = device.storage, device.isConnected {
                    StorageBar(storage: s)
                } else if let v = device.volume, device.isConnected {
                    CapacityBar(used: v.usedCapacity, total: v.totalCapacity)
                }
                if let v = device.volume, device.isConnected {
                    if let note = v.capabilities.limitationNote {
                        Label(note, systemImage: "info.circle").font(.caption).foregroundStyle(.secondary)
                    }
                }

            }
        }
    }

    private func subtitle(_ d: DeviceSnapshot) -> String {
        guard let v = d.volume else { return "Aguardando conexão" }
        return [v.fileSystemDescription, Fmt.bytes(v.totalCapacity), v.isReadOnly ? "Somente leitura" : "Leitura e gravação"].joined(separator: " · ")
    }
}

private struct IssuesCard: View {
    @Environment(AppModel.self) private var model
    var issues: [MirrorCore.Issue]
    var body: some View {
        Card(title: "Precisam da sua atenção") {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(issues.prefix(5)) { issue in
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).symbolRenderingMode(.hierarchical)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(issue.relativePath.isEmpty ? model.folderName(issue.folderID) : (issue.relativePath as NSString).lastPathComponent)
                                .font(.callout.weight(.medium)).lineLimit(1).truncationMode(.middle)
                            Text(issue.displayMessage).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                if issues.count > 5 {
                    Button("Ver todos os \(issues.count) itens") { model.section = .folders }.buttonStyle(.link)
                }
            }
        }
    }
}
