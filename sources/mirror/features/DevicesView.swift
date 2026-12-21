import MirrorPresentation
import SwiftUI
import MirrorCore

/// The chosen device only: its space, how it is recognized, its options. Choosing another device happens in
/// the "Trocar dispositivo" sheet; folders are managed in Pastas.
struct DevicesView: View {
    @Environment(AppModel.self) private var model
    @State private var confirmForget = false
    @State private var showTechnical = false
    @State private var showSpaceSteps = false

    var body: some View {
        PageScroll(section: .devices) {
            VStack(alignment: .leading, spacing: 0) {
                PageHeader(title: "Dispositivo", subtitle: "Onde as cópias ficam guardadas") {
                    if model.snapshot.device != nil {
                        Menu {
                            Button("Atualizar informações") { model.refreshVolumes() }
                            Divider()
                            Button("Remover seleção…", role: .destructive) { confirmForget = true }
                        } label: { Image(systemName: "ellipsis") }
                            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                            .frame(width: 30, height: 28)
                            .background(MirrorPalette.surface, in: RoundedRectangle(cornerRadius: 6))
                            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(MirrorPalette.line))
                            .help("Mais ações")
                        Button { model.showDeviceSetup = true } label: {
                            Label { Text("Trocar dispositivo") } icon: { MirrorGlyph(.drive, size: 13) }
                        }
                        .buttonStyle(MirrorButtonStyle())
                        .disabled(model.choosingDevice)
                    }
                }
                Group {
                    if let device = model.snapshot.device {
                        content(device)
                    } else {
                        VStack(alignment: .leading, spacing: 14) {
                            WorkspaceEmptyState(title: "Selecione o dispositivo externo", symbol: "externaldrive.badge.plus",
                                                message: "Escolha o USB, SSD ou HD que vai receber as cópias.")
                            DeviceSelectionList().frame(maxWidth: 640)
                        }
                    }
                }
                .animation(Motion.connection, value: model.snapshot.device?.isConnected)
                .animation(Motion.expand, value: model.snapshot.device?.problem != nil)
                .padding(.horizontal, WorkspaceLayout.inset)
                .padding(.bottom, WorkspaceLayout.inset)
            }
        }
        .alert("Remover a seleção deste dispositivo?", isPresented: $confirmForget) {
            Button("Cancelar", role: .cancel) {}
            Button("Remover seleção", role: .destructive) { model.forgetDestination() }
        } message: {
            Text("O espelhamento será interrompido. As pastas de origem e as cópias existentes serão mantidas.")
        }
        .alert("Como reformatar o dispositivo", isPresented: $showSpaceSteps) {
            Button("Agora não", role: .cancel) {}
            Button("Abrir Utilitário de Disco") { Finder.openDiskUtility() }
        } message: {
            Text(SpaceAdvice.steps.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n\n"))
        }
    }

    @ViewBuilder private func content(_ device: DeviceSnapshot) -> some View {
        let awaiting = model.snapshot.folders.filter { $0.status == .awaitingAuthorization }
        VStack(alignment: .leading, spacing: WorkspaceLayout.gap) {
            if let problem = device.problem {
                NoticeBox(title: "Verificação necessária", message: problem.message)
            }
            if !awaiting.isEmpty {
                NoticeBox(glyph: .shield, title: awaiting.count == 1 ? "1 pasta aguarda autorização neste dispositivo"
                                                                      : "\(awaiting.count) pastas aguardam autorização neste dispositivo",
                          message: "Nada é copiado para ele antes disso.") {
                    Button("Ver pastas") { model.section = .folders }
                }
            }
            Card { overview(device) }
            if let advice = Presentation.spaceAdvice(device, folders: model.snapshot.folders) {
                NoticeBox(glyph: .drive, tone: .neutral, title: advice.title, message: advice.message) {
                    Button("Como resolver…") { showSpaceSteps = true }
                }
            }
            Card(title: "Configuração") {
                CardRow(title: "Pasta padrão para novas cópias",
                        detail: device.defaultFolder.isEmpty ? "Pasta com o nome da origem, na raiz" : device.defaultFolder) {
                    HStack(spacing: 6) {
                        if device.defaultFolder != device.rootName {
                            Button("Usar \(device.rootName)") { model.setDefaultFolder(nil) }
                        }
                        Button("Alterar…") {
                            guard let path = device.volume?.path else { return }
                            DeviceFolderPicker.pick(volumePath: path, message: "Escolha a pasta padrão para novas cópias.") { relative in
                                if let relative { model.setDefaultFolder(relative) } else { NSSound.beep() }
                            }
                        }
                        .disabled(!device.isConnected)
                    }
                    .buttonStyle(MirrorButtonStyle(compact: true))
                }
                CardDivider()
                CardRow(title: "Reconhecimento", detail: "Pela identidade do volume. Outro disco com o mesmo nome não é usado.") {
                    MirrorGlyph(.shield, size: 18).foregroundStyle(device.problem == nil ? MirrorPalette.success : MirrorPalette.warning)
                }
            }
            if let volume = device.volume {
                Card(title: "Detalhes técnicos") {
                    Button {
                        withAnimation(Motion.expand) { showTechnical.toggle() }
                    } label: {
                        HStack {
                            Text(showTechnical ? "Ocultar detalhes" : "Formato, identificador e localização")
                                .font(MirrorType.body)
                                .foregroundStyle(MirrorPalette.muted)
                            Spacer()
                            Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(MirrorPalette.muted)
                                .rotationEffect(.degrees(showTechnical ? 180 : 0))
                        }
                        .padding(.horizontal, WorkspaceLayout.rowInset).frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .hoverHighlight()
                    Collapsible(expanded: showTechnical) {
                        VStack(spacing: 0) {
                            CardDivider()
                            CardRow(title: "Formato", detail: [volume.fileSystemDescription, volume.capabilities.limitationNote].compactMap { $0 }.joined(separator: ". "))
                            if let uuid = volume.uuid {
                                CardDivider()
                                CardRow(title: "Identificador do volume", detail: uuid, mono: true)
                            }
                            CardDivider()
                            CardRow(title: "Localização", detail: volume.path, mono: true).copyPath(volume.path)
                            if let root = device.rootPath {
                                CardDivider()
                                CardRow(title: "Área de controle do Mirror", detail: Fmt.path(root), mono: true) {
                                    Button("Abrir no Finder") { Finder.open(root) }.buttonStyle(MirrorButtonStyle(compact: true))
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    /// Name, state and space, the heart of the page.
    private func overview(_ device: DeviceSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                MirrorGlyph(.drive, size: 34, lineWidth: 1.2).foregroundStyle(MirrorPalette.text)
                    .opacity(device.isConnected ? 1 : 0.5)
                VStack(alignment: .leading, spacing: 2) {
                    Text(device.volume?.name ?? device.name).font(.system(size: 17, weight: .semibold)).tracking(-0.4)
                        .lineLimit(1).truncationMode(.middle).help(device.volume?.name ?? device.name)
                    Text(formatLine(device)).font(MirrorType.caption).foregroundStyle(MirrorPalette.muted)
                }
                Spacer()
                HStack(spacing: 6) {
                    StatusDot(kind: device.isConnected ? (device.problem == nil ? .success : .attention) : .outlined, size: 7)
                    Text(Presentation.connectionLabel(model.snapshot))
                        .contentTransition(.opacity).fixedSize()
                }
                .font(.system(size: 11, weight: .medium))
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(MirrorPalette.canvas, in: Capsule())
                .overlay(Capsule().strokeBorder(MirrorPalette.line))
            }
            .padding(18)
            Hairline()
            VStack(alignment: .leading, spacing: 12) {
                if device.isConnected, let volume = device.volume {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(Fmt.bytes(volume.availableCapacity)).font(.system(size: 28, weight: .medium)).tracking(-1)
                            .contentTransition(.numericText())
                            .animation(Motion.counter, value: volume.availableCapacity)
                        Text("disponíveis de \(Fmt.bytes(volume.totalCapacity))").font(MirrorType.body).foregroundStyle(MirrorPalette.muted)
                    }
                    .monospacedDigit()
                    if let storage = device.storage { StorageBar(storage: storage) }
                    else { CapacityBar(used: volume.usedCapacity, total: volume.totalCapacity) }
                } else {
                    Text(model.snapshot.deviceEjected ? "Ejetado com segurança. Conecte-o para continuar de onde parou."
                                                       : "Conecte o dispositivo para ver o espaço disponível.")
                        .font(MirrorType.body).foregroundStyle(MirrorPalette.muted)
                }
            }
            .padding(18)
        }
    }

    private func formatLine(_ d: DeviceSnapshot) -> String {
        guard let v = d.volume else { return "Aguardando conexão" }
        return [v.fileSystemDescription, Fmt.bytes(v.totalCapacity), v.isReadOnly ? "Somente leitura" : nil].compactMap { $0 }.joined(separator: " · ")
    }
}
