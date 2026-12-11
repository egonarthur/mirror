import SwiftUI
import MirrorCore

/// The same live, engine-provided device list is used in onboarding and the device sheet.
struct DeviceSelectionList: View {
    @Environment(AppModel.self) private var model
    var includeCurrent = true
    @State private var pending: VolumeInfo?
    private var volumes: [VolumeInfo] { model.snapshot.availableVolumes.filter { includeCurrent || !isCurrent($0) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if volumes.isEmpty {
                Label("Conecte um USB, SSD ou HD ao Mac. Ele aparecerá aqui.", systemImage: "cable.connector")
                    .foregroundStyle(.secondary).padding(.vertical, 16)
            } else {
                ForEach(volumes) { volume in
                    HStack(spacing: 12) {
                        Image(systemName: "externaldrive.fill").font(.title2).foregroundStyle(Color.accentColor)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(volume.name).font(.headline).lineLimit(2).truncationMode(.middle)
                            Text("\(Fmt.bytes(volume.availableCapacity)) livres de \(Fmt.bytes(volume.totalCapacity))")
                                .font(.caption).foregroundStyle(.secondary)
                            if volume.isReadOnly { Text("Somente leitura").font(.caption).foregroundStyle(.orange) }
                        }
                        Spacer(minLength: 8)
                        Button(isCurrent(volume) ? "Selecionado" : "Selecionar") { pending = volume }
                            .disabled(volume.isReadOnly || isCurrent(volume) || model.choosingDevice)
                    }.padding(.vertical, 10)
                    if volume.id != volumes.last?.id { Divider() }
                }
            }
            if model.choosingDevice {
                HStack { ProgressView().controlSize(.small); Text("Preparando dispositivo…").font(.callout).foregroundStyle(.secondary) }
            }
            Button("Atualizar dispositivos", systemImage: "arrow.clockwise") { model.refreshVolumes() }
                .buttonStyle(.link).font(.caption).disabled(model.choosingDevice)
        }
        .onAppear { model.refreshVolumes() }
        .confirmationDialog("Usar \(pending?.name ?? "") para o espelho?",
                            isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }), titleVisibility: .visible) {
            Button("Usar este dispositivo") {
                if let pending { model.chooseDestination(pending) }
                pending = nil
            }
        } message: { Text(confirmation) }
    }

    private func isCurrent(_ volume: VolumeInfo) -> Bool {
        guard model.snapshot.device?.isConnected == true, let current = model.snapshot.device?.volume else { return false }
        return current.uuid.map { $0 == volume.uuid } ?? (current.path == volume.path)
    }

    private var confirmation: String {
        var text = "O dispositivo não será formatado. O Mirror criará uma pequena área de controle e só copiará arquivos depois de você escolher a origem e confirmar o local da cópia."
        if model.snapshot.device != nil {
            text += " As cópias no dispositivo anterior serão mantidas. Cada origem precisa ser autorizada no dispositivo escolhido; autorizações anteriores dele são preservadas."
        }
        if let note = pending?.capabilities.limitationNote { text += "\n\n" + note }
        return text
    }
}

struct DeviceSetupView: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Selecione o dispositivo externo").font(.title2.weight(.semibold))
            Text("Escolha um dos dispositivos conectados ao Mac.").foregroundStyle(.secondary)
            ScrollView { DeviceSelectionList() }.frame(minHeight: 180, maxHeight: 340)
            HStack { Spacer(); Button("Fechar") { dismiss() }.keyboardShortcut(.cancelAction) }
        }.padding(24).frame(width: 520)
    }
}

struct SetupSteps: View {
    var current: Int
    var body: some View {
        HStack(spacing: 10) {
            ForEach(Array(["Dispositivo", "Origem", "Local da cópia"].enumerated()), id: \.offset) { index, title in
                if index > 0 { Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary) }
                Text("\(index + 1). \(title)").font(.callout.weight(index + 1 == current ? .semibold : .regular))
                    .foregroundStyle(index + 1 == current ? Color.primary : Color.secondary)
            }
        }.accessibilityElement(children: .combine)
    }
}
