import SwiftUI
import MirrorCore

/// The same live, engine-provided device list is used in onboarding and the device sheet.
struct DeviceSelectionList: View {
    @Environment(AppModel.self) private var model
    var includeCurrent = true
    @State private var selectedID: VolumeInfo.ID?
    @State private var confirming: VolumeInfo?

    private var volumes: [VolumeInfo] {
        model.snapshot.availableVolumes.filter { includeCurrent || !isCurrent($0) }
    }
    private var eligible: [VolumeInfo] { volumes.filter { !$0.isReadOnly && !$0.isDiskImage } }
    private var other: [VolumeInfo] { volumes.filter { $0.isReadOnly || $0.isDiskImage } }
    private var selection: VolumeInfo? { eligible.first { $0.id == selectedID && !isCurrent($0) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if eligible.isEmpty {
                WorkspaceEmptyState(
                    title: "Nenhum dispositivo disponível",
                    symbol: "cable.connector",
                    message: "Conecte um USB, SSD ou HD com permissão de gravação."
                )
                .padding(.vertical, 8)
            } else {
                VStack(spacing: 8) {
                    ForEach(eligible) { volume in
                        let current = isCurrent(volume)
                        let selected = selection?.id == volume.id
                        Button {
                            selectedID = selectedID == volume.id ? nil : volume.id
                        } label: {
                            deviceRow(volume, current: current, selected: selected)
                        }
                        .buttonStyle(.plain)
                        .disabled(current || model.choosingDevice)
                        .accessibilityAddTraits(selected || current ? .isSelected : [])
                        .accessibilityHint(selected ? "Ative novamente para desmarcar" : "")
                    }
                }
            }
            if !other.isEmpty {
                DisclosureGroup("Volumes indisponíveis (\(other.count))") {
                    ForEach(other) { volume in
                        LabeledContent(volume.name, value: volume.isDiskImage ? "Imagem de disco" : "Somente leitura")
                            .font(.callout)
                    }
                    .padding(.top, 6)
                }
                .font(.callout)
                .foregroundStyle(.secondary)
            }
            HStack {
                Button("Atualizar", systemImage: "arrow.clockwise") { model.refreshVolumes() }
                    .buttonStyle(.borderless)
                    .disabled(model.choosingDevice)
                Spacer()
                if model.choosingDevice {
                    ProgressView().controlSize(.small).accessibilityLabel("Preparando dispositivo")
                }
                if eligible.contains(where: { !isCurrent($0) }) {
                    Button("Continuar") { confirming = selection }
                        .buttonStyle(MirrorPrimaryButtonStyle())
                        .keyboardShortcut(.defaultAction)
                        .disabled(selection == nil || model.choosingDevice)
                        .help(selection == nil ? "Selecione um dispositivo para continuar" : "Confirmar o dispositivo escolhido")
                }
            }
        }
        .onAppear { model.refreshVolumes() }
        .onChange(of: selection?.id) { _, newSelection in
            guard newSelection == nil else { return }
            selectedID = nil
            confirming = nil
        }
        .confirmationDialog(
            "Usar \(confirming?.name ?? "") para o espelho?",
            isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }),
            titleVisibility: .visible, presenting: confirming
        ) { volume in
            Button("Usar este dispositivo") {
                if let live = eligible.first(where: { $0.id == volume.id && $0.path == volume.path && !isCurrent($0) }) {
                    model.chooseDestination(live)
                }
                confirming = nil
            }
        } message: { volume in Text(confirmation(for: volume)) }
    }

    private func deviceRow(_ volume: VolumeInfo, current: Bool, selected: Bool) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: "externaldrive")
                .font(.title3.weight(.medium))
                .foregroundStyle(MirrorPalette.brand)
                .frame(width: 36, height: 36)
                .background(MirrorPalette.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 9))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 7) {
                Text(volume.name).font(.headline).lineLimit(2)
                Text(volume.fileSystemDescription)
                    .font(.caption).foregroundStyle(.secondary)
                CapacityBar(used: volume.usedCapacity, total: volume.totalCapacity)
            }
            VStack(alignment: .trailing, spacing: 7) {
                Image(systemName: current || selected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(current || selected ? MirrorPalette.brand : Color.secondary)
                Text(current ? "Em uso" : selected ? "Selecionado" : "Disponível")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(width: 74, alignment: .trailing)
            .accessibilityHidden(true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(selected ? MirrorPalette.accent.opacity(0.10) : MirrorPalette.surface.opacity(0.65),
                    in: RoundedRectangle(cornerRadius: 12))
        .contentShape(RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .combine)
        .accessibilityValue(current ? "Em uso" : selected ? "Selecionado para continuar" : "Disponível")
    }

    private func isCurrent(_ volume: VolumeInfo) -> Bool {
        guard model.snapshot.device?.isConnected == true, let current = model.snapshot.device?.volume else { return false }
        return current.uuid.map { $0 == volume.uuid } ?? (current.path == volume.path)
    }

    private func confirmation(for volume: VolumeInfo) -> String {
        var text = "O dispositivo não será formatado. O Mirror criará uma pequena área de controle e só copiará arquivos depois de você escolher a origem e confirmar o local da cópia."
        if model.snapshot.device != nil {
            text += " As cópias no dispositivo anterior serão mantidas. Cada origem precisa ser autorizada no dispositivo escolhido; autorizações anteriores dele são preservadas."
        }
        if let note = volume.capabilities.limitationNote { text += "\n\n" + note }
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
        }
        .padding(WorkspaceLayout.panelInset)
        .frame(width: 520)
        .background(MirrorPalette.canvas)
        .tint(MirrorPalette.accent)
        .accentColor(MirrorPalette.accent)
    }
}

struct SetupSteps: View {
    var current: Int
    private let titles = ["Dispositivo", "Origem", "Destino"]
    var body: some View {
        HStack(spacing: 6) {
            ForEach(Array(titles.enumerated()), id: \.offset) { index, title in
                let step = index + 1
                VStack(alignment: .leading, spacing: 7) {
                    Capsule().fill(step <= current ? MirrorPalette.accent : MirrorPalette.surface)
                        .frame(height: 3)
                    Text(title).font(.caption.weight(step == current ? .semibold : .regular))
                        .foregroundStyle(step == current ? Color.primary : Color.secondary)
                }
            }
        }
        .frame(maxWidth: 420)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Etapa \(current) de 3: \(titles[current - 1])")
    }
}
