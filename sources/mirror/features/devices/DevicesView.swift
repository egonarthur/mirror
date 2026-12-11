import SwiftUI
import MirrorCore

struct DevicesView: View {
    @Environment(AppModel.self) private var model
    @State private var confirmForget = false

    private var otherVolumes: [VolumeInfo] {
        model.snapshot.availableVolumes.filter { volume in
            guard let current = model.snapshot.device?.volume else { return true }
            if let uuid = current.uuid { return volume.uuid != uuid }
            return volume.path != current.path
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: WorkspaceLayout.section) {
                WorkspaceHeading(title: "Dispositivos")
                if let device = model.snapshot.device {
                    DeviceCard()
                    HStack(spacing: 12) {
                        Button("Trocar dispositivo…") { model.showDeviceSetup = true }
                        Menu {
                            Button("Remover seleção…", role: .destructive) { confirmForget = true }
                        } label: {
                            Label("Mais ações do dispositivo", systemImage: "ellipsis.circle")
                                .labelStyle(.iconOnly)
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .fixedSize()
                    }
                    .buttonStyle(.bordered)
                    .disabled(model.choosingDevice)
                    if let problem = device.problem {
                        Label(problem.message, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                    }
                    Divider()
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Pastas neste dispositivo").font(.headline)
                        let awaiting = model.snapshot.folders.filter { $0.status == .awaitingAuthorization }
                        if model.snapshot.folders.isEmpty {
                            Button("Adicionar pasta de origem…") { model.beginAddFolders() }.disabled(!device.isConnected)
                        } else {
                            Text("\(model.snapshot.folders.filter { $0.destinationPath != nil }.count) de \(model.snapshot.folders.count) pastas autorizadas").foregroundStyle(.secondary)
                            ForEach(awaiting) { folder in
                                HStack {
                                    Label(folder.name, systemImage: "lock").lineLimit(1).truncationMode(.middle)
                                    Spacer()
                                    Button("Autorizar…") { model.changingDestination = folder }.disabled(!device.isConnected)
                                }
                            }
                            Button("Gerenciar pastas") { model.section = .folders }.buttonStyle(.link)
                        }
                    }
                    Divider()
                    DisclosureGroup("Opções do dispositivo") {
                    VStack(alignment: .leading, spacing: 12) {
                        LabeledContent("Pasta padrão", value: device.defaultFolder.isEmpty ? "Pasta da origem na raiz" : device.defaultFolder)
                        HStack {
                            Button("Alterar pasta padrão…") {
                                guard let path = device.volume?.path else { return }
                                DeviceFolderPicker.pick(volumePath: path, message: "Escolha a pasta padrão para novas cópias.") { relative in
                                    if let relative { model.setDefaultFolder(relative) } else { NSSound.beep() }
                                }
                            }.disabled(!device.isConnected)
                            if device.defaultFolder != device.rootName { Button("Usar \(device.rootName)") { model.setDefaultFolder(nil) } }
                        }
                    DisclosureGroup("Detalhes do dispositivo") {
                        VStack(alignment: .leading, spacing: 8) {
                            if let volume = device.volume {
                                LabeledContent("Formato", value: volume.fileSystemDescription)
                                if let note = volume.capabilities.limitationNote {
                                    Text(note).foregroundStyle(.secondary)
                                }
                                if let uuid = volume.uuid { LabeledContent("Identificador", value: uuid).textSelection(.enabled) }
                                LabeledContent("Localização", value: volume.path).textSelection(.enabled)
                            }
                            if let root = device.rootPath {
                                Button("Abrir pasta de controle no Finder") { Finder.open(root) }
                            }
                        }.font(.caption).padding(.top, 8)
                    }
                    }.padding(.top, 10)
                    }
                    if !otherVolumes.isEmpty {
                        Divider()
                        DisclosureGroup("Outros dispositivos conectados") {
                            DeviceSelectionList(includeCurrent: false).padding(.top, 8)
                        }
                    }
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        WorkspaceEmptyState(
                            title: "Selecione o dispositivo externo",
                            symbol: "externaldrive.badge.plus",
                            message: "Escolha o USB, SSD ou HD que vai receber as cópias."
                        )
                        DeviceSelectionList()
                    }
                }

            }.workspaceColumn()
        }
        .toolbar {
            if model.snapshot.device != nil && otherVolumes.isEmpty {
                Button("Atualizar", systemImage: "arrow.clockwise") { model.refreshVolumes() }
            }
        }
        .alert("Remover a seleção deste dispositivo?", isPresented: $confirmForget) {
            Button("Cancelar", role: .cancel) {}
            Button("Remover seleção", role: .destructive) { model.forgetDestination() }
        } message: {
            Text("O espelhamento será interrompido. As pastas de origem e as cópias existentes serão mantidas.")
        }
    }
}
