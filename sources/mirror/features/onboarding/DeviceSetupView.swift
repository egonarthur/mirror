import SwiftUI
import MirrorCore

/// Lists external volumes and lets the user pick the destination. Nothing is written until confirmed,
/// and then only the "Mirror" folder is created.
struct DeviceSetupView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var pending: VolumeInfo?

    var body: some View {
        let volumes = model.snapshot.availableVolumes
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: "externaldrive.badge.plus").font(.largeTitle).foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Escolha o dispositivo de destino").font(.title2.weight(.semibold))
                    Text("Escolha onde guardar as cópias. Depois, autorize as pastas e seus destinos.")
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }

            if volumes.isEmpty {
                ContentUnavailableView("Nenhum dispositivo externo", systemImage: "cable.connector",
                                       description: Text("Conecte um SSD, HD ou pen-drive. Ele aparecerá aqui automaticamente."))
                    .frame(maxWidth: .infinity, minHeight: 200)
            } else {
                ScrollView {
                    VStack(spacing: 10) {
                        ForEach(volumes) { v in VolumeRow(volume: v, isCurrent: isCurrent(v)) { pending = v } }
                    }
                }
                .frame(minHeight: 200, maxHeight: 360)
            }

            HStack {
                Button { model.refreshVolumes() } label: { Label("Atualizar lista", systemImage: "arrow.clockwise") }
                Spacer()
                Button("Agora não") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(24)
        .frame(width: 560)
        .onAppear { model.refreshVolumes() }
        .confirmationDialog("Usar \(pending?.name ?? "") como destino?", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                            titleVisibility: .visible) {
            Button("Usar este dispositivo") {
                if let v = pending { model.chooseDestination(v) }
                pending = nil
            }
        } message: {
            Text(confirmMessage)
        }
    }

    private var confirmMessage: String {
        var s = "O Mirror criará uma pasta de controle em \(pending?.name ?? ""). Você define o destino de cada pasta antes de autorizar o espelhamento. Nenhum outro arquivo do dispositivo será alterado, e o dispositivo não será formatado."
        if model.snapshot.device != nil, let p = pending, !isCurrent(p) {
            s += "\n\nO dispositivo atual deixará de ser usado; os arquivos que já estão nele serão mantidos."
        }
        if !model.snapshot.folders.isEmpty, let p = pending, !isCurrent(p) {
            s += "\n\nNenhuma pasta será copiada para ele automaticamente: cada pasta precisa da sua autorização neste dispositivo, com a escolha de onde a cópia fica. Pastas já autorizadas nele antes continuam nos mesmos lugares."
        }
        if let note = pending?.capabilities.limitationNote { s += "\n\n" + note }
        return s
    }

    private func isCurrent(_ v: VolumeInfo) -> Bool {
        guard let cur = model.snapshot.device?.volume else { return false }
        return cur.uuid != nil ? cur.uuid == v.uuid : cur.path == v.path
    }
}

private struct VolumeRow: View {
    var volume: VolumeInfo
    var isCurrent: Bool
    var choose: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: volume.isRemovable ? "externaldrive.fill" : "internaldrive.fill")
                .font(.title).foregroundStyle(Color.accentColor.gradient).frame(width: 34)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(volume.name).font(.headline).lineLimit(2).truncationMode(.middle)
                    if isCurrent { Text("Selecionado").font(.caption).padding(.horizontal, 6).padding(.vertical, 2).background(.green.opacity(0.15), in: Capsule()) }
                    if volume.isReadOnly { Text("Somente leitura").font(.caption).foregroundStyle(.orange) }
                }
                Text("\(volume.fileSystemDescription) · \(Fmt.bytes(volume.totalCapacity))").font(.caption).foregroundStyle(.secondary)
                CapacityBar(used: volume.usedCapacity, total: volume.totalCapacity)
                if volume.uuid == nil {
                    Label("Este formato não informa um identificador único; o Mirror usará uma marca própria gravada no dispositivo.", systemImage: "info.circle")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Button(isCurrent ? "Em uso" : "Escolher", action: choose)
                .buttonStyle(.bordered)
                .disabled(volume.isReadOnly || isCurrent)
        }
        .padding(14)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}
