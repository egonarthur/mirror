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
            VStack(alignment: .leading, spacing: 24) {
                if let device = model.snapshot.device {
                    DeviceCard(showManagement: false)
                    if let problem = device.problem {
                        Label(problem.message, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                    }
                    Divider()
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Autorização das pastas").font(.headline)
                        let awaiting = model.snapshot.folders.filter { $0.status == .awaitingAuthorization }
                        Text("Conectar um dispositivo não autoriza o espelhamento. Cada pasta tem seu próprio destino e autorização.")
                            .font(.callout).foregroundStyle(.secondary)
                        if model.snapshot.folders.isEmpty {
                            Button("Adicionar pastas…") { model.beginAddFolders() }.disabled(!device.isConnected)
                        } else {
                            Text("\(model.snapshot.folders.filter { $0.destinationPath != nil }.count) de \(model.snapshot.folders.count) pastas com destino autorizado")
                                .font(.callout)
                            ForEach(awaiting) { folder in
                                HStack {
                                    Label(folder.name, systemImage: "lock").lineLimit(1).truncationMode(.middle)
                                    Spacer()
                                    Button("Autorizar…") { model.changingDestination = folder }.disabled(!device.isConnected)
                                }
                            }
                            Button("Ver associações de pastas") { model.section = .folders }.buttonStyle(.link)
                        }
                    }
                    Divider()
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Destino para novas pastas").font(.headline)
                        LabeledContent("Pasta padrão", value: device.defaultFolder.isEmpty ? "Raiz do dispositivo" : device.defaultFolder)
                        HStack {
                            Button("Alterar pasta padrão…") {
                                guard let path = device.volume?.path else { return }
                                DeviceFolderPicker.pick(volumePath: path, message: "Escolha ou crie a pasta onde as novas cópias serão criadas.") { rel in
                                    if let rel { model.setDefaultFolder(rel) } else { NSSound.beep() }
                                }
                            }.disabled(!device.isConnected)
                            if device.defaultFolder != device.rootName {
                                Button("Usar \(device.rootName)") { model.setDefaultFolder(nil) }
                            }
                        }
                        Text("Cada associação pode usar uma pasta diferente. Só as pastas autorizadas serão gerenciadas.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    DisclosureGroup("Detalhes do dispositivo") {
                        VStack(alignment: .leading, spacing: 8) {
                            if let volume = device.volume {
                                LabeledContent("Formato", value: volume.fileSystemDescription)
                                if let uuid = volume.uuid { LabeledContent("Identificador", value: uuid).textSelection(.enabled) }
                                LabeledContent("Localização", value: volume.path).textSelection(.enabled)
                            }
                            if let root = device.rootPath {
                                Button("Abrir pasta de controle no Finder") { Finder.open(root) }
                            }
                        }.font(.caption).padding(.top, 8)
                    }
                    Button("Deixar de usar este dispositivo…", role: .destructive) { confirmForget = true }
                } else {
                    ContentUnavailableView {
                        Label("Escolha seu dispositivo", systemImage: "externaldrive.badge.plus")
                    } description: {
                        Text("Um SSD, HD ou pen-drive para receber as cópias das suas pastas.")
                    } actions: {
                        Button("Escolher dispositivo…") { model.showDeviceSetup = true }.buttonStyle(.bordered)
                    }
                }
                if !otherVolumes.isEmpty {
                    Divider()
                    Text("Outros dispositivos conectados").font(.headline)
                    ForEach(otherVolumes) { volume in
                        HStack(spacing: 12) {
                            Image(systemName: "externaldrive").font(.title2).foregroundStyle(.secondary)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(volume.name).font(.headline).lineLimit(1).truncationMode(.middle)
                                Text("\(Fmt.bytes(volume.availableCapacity)) livres · \(volume.fileSystemDescription)").font(.caption).foregroundStyle(.secondary)
                                Text("Não selecionado · não recebe cópias").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Escolher…") { model.showDeviceSetup = true }.disabled(volume.isReadOnly)
                        }
                    }
                }
            }.padding(28).frame(maxWidth: 820).frame(maxWidth: .infinity)
        }
        .navigationTitle("Dispositivos")
        .toolbar {
            Button("Escolher dispositivo…", systemImage: "externaldrive.badge.plus") { model.showDeviceSetup = true }
            Button("Atualizar", systemImage: "arrow.clockwise") { model.refreshVolumes() }
        }
        .confirmationDialog("Deixar de usar este dispositivo?", isPresented: $confirmForget, titleVisibility: .visible) {
            Button("Deixar de usar", role: .destructive) { model.forgetDestination() }
        } message: { Text("O espelhamento para. Os arquivos que já estão no dispositivo serão mantidos.") }
    }
}
