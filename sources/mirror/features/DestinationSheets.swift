import MirrorPresentation
import SwiftUI
import MirrorCore

/// Native folder picker restricted to the destination device. Returns a path relative to the device root
/// ("" = the root itself). The service validates the choice again before using it.
enum DeviceFolderPicker {
    @MainActor
    static func pick(volumePath: String, message: String, _ completion: @escaping (String?) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.directoryURL = URL(fileURLWithPath: volumePath, isDirectory: true)
        panel.prompt = "Escolher"
        panel.message = message
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            completion(relative(url.standardizedFileURL.path, to: volumePath))
        }
    }

    /// nil when the chosen folder is not on the device.
    static func relative(_ path: String, to volume: String) -> String? {
        if path == volume { return "" }
        guard path.hasPrefix(volume + "/") else { return nil }
        return String(path.dropFirst(volume.count + 1))
    }
}

/// Everyday choices as radio buttons; an existing folder and the legacy layouts stay one click away.
/// The selected radio always describes the option that will be used.
private struct DestinationOptionPicker: View {
    @Binding var option: DestinationOption
    var rootName: String
    var volumePath: String
    var volumeName: String
    var sourceName: String? = nil

    private var newFolderOption: DestinationOption {
        if case .newFolder = option { return option }
        return .newFolder(sourceName ?? "Espelho")
    }

    private var choices: [DestinationOption] {
        var list: [DestinationOption] = sourceName != nil ? [newFolderOption, .flatRoot] : [.mirror, .root]
        if !list.contains(option) { list.append(option) }
        return list
    }

    private func label(_ o: DestinationOption) -> String {
        switch o {
        case .newFolder: return "Nova pasta no dispositivo (recomendado)"
        case .flatRoot: return "Raiz do dispositivo, sem criar pasta"
        case .mirror: return sourceName != nil ? "Dentro da pasta \(rootName)" : "Dentro da pasta \(rootName) (recomendado)"
        case .root: return sourceName != nil ? "Pasta com o nome da origem na raiz" : "Uma pasta por origem na raiz"
        case .custom(let rel): return "Pasta escolhida: " + rel
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if sourceName == nil {
                Text("Cada origem ficará em uma pasta com o seu nome.").font(.callout).foregroundStyle(.secondary)
            }
            Picker("Local da cópia", selection: $option) {
                ForEach(choices, id: \.self) { Text(label($0)).tag($0) }
            }.pickerStyle(.radioGroup).labelsHidden()
            if case .newFolder(let name) = option {
                VStack(alignment: .leading, spacing: 6) {
                    TextField("Nome da pasta", text: Binding(get: { name }, set: { option = .newFolder($0) }))
                        .textFieldStyle(.roundedBorder).accessibilityLabel("Nome da nova pasta no dispositivo")
                    Text("Nova pasta em \(volumeName).").font(.caption).foregroundStyle(.secondary)
                }.padding(.leading, 20)
            }
            if option == .flatRoot {
                Text("Os arquivos existentes são preservados. Itens com nomes em conflito ficam pendentes.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 20)
            }
            HStack(spacing: 16) {
                Button("Escolher pasta existente…") {
                    DeviceFolderPicker.pick(volumePath: volumePath, message: "Escolha uma pasta do dispositivo para receber a cópia.") { rel in
                        guard let rel else { NSSound.beep(); return }
                        option = rel.isEmpty && sourceName != nil ? .flatRoot : DestinationOption(base: rel, rootName: rootName)
                    }
                }.buttonStyle(.link)
                if sourceName != nil {
                    Menu("Outros locais") {
                        Button("Dentro da pasta \(rootName)") { option = .mirror }
                        Button("Pasta com o nome da origem na raiz") { option = .root }
                    }
                    .menuStyle(.borderlessButton).fixedSize()
                }
            }.font(.callout)
        }
    }
}

/// One line per source: final path and what will happen there.
struct PlanRow: View {
    var plan: DestinationPlan

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Label("\((plan.sourcePath as NSString).lastPathComponent) · Mac", systemImage: "laptopcomputer").font(.callout.weight(.medium)).lineLimit(2)
            if !plan.displayPath.isEmpty {
                Label("→ " + (plan.contentsAtVolumeRoot ? "Raiz do dispositivo · arquivos soltos" : plan.relativePath), systemImage: "externaldrive")
                    .font(.caption).foregroundStyle(.secondary)
                    .lineLimit(2).truncationMode(.middle).textSelection(.enabled).help(plan.displayPath)
            }
            Text(stateText).font(.caption.weight(stateColor == MirrorPalette.muted ? .regular : .semibold)).foregroundStyle(stateColor)
        }
    }

    private var stateText: String {
        if plan.contentsAtVolumeRoot { return "Os demais arquivos do dispositivo serão preservados." }
        switch plan.state {
        case .willCreate: return "A pasta será criada."
        case .empty: return "A pasta existe e está vazia."
        case .previousCopy(let n): return "Contém uma cópia anterior desta mesma pasta (\(Fmt.count(n)) itens), que pode ser reaproveitada."
        case .occupied(let n): return "Já contém \(Fmt.count(n)) itens que não foram copiados pelo Mirror."
        case .invalid(let m): return m
        }
    }

    private var stateColor: Color {
        switch plan.state {
        case .willCreate, .empty: return MirrorPalette.muted
        case .previousCopy, .occupied: return MirrorPalette.warning
        case .invalid: return MirrorPalette.danger
        }
    }
}

/// Explains what using a folder that already has files means, and asks for explicit consent.
private struct ConsentToggle: View {
    var plans: [DestinationPlan]
    @Binding var accepted: Bool

    var body: some View {
        let occupied = plans.first { if case .occupied = $0.state { return true }; return false }
        VStack(alignment: .leading, spacing: 8) {
            if let p = occupied, case .occupied(let n) = p.state {
                Label("Esta pasta já tem \(Fmt.count(n)) \(n == 1 ? "item" : "itens") que não \(n == 1 ? "foi copiado" : "foram copiados") pelo Mirror.",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.callout.weight(.semibold)).foregroundStyle(MirrorPalette.caution)
                VStack(alignment: .leading, spacing: WorkspaceLayout.labelSpacing) {
                    Text("Se você continuar, o Mirror passa a **gerenciar** \(p.displayPath) como espelho da pasta do Mac:")
                    Text("• o conteúdo dela será mantido igual ao da origem;")
                    Text("• arquivos dela que não existem na origem poderão ser excluídos;")
                    Text("• nenhuma exclusão acontecerá sem a sua confirmação (o aviso mostra quantos itens e exemplos);")
                    Text("• nada fora desta pasta será tocado.")
                    Text("Recomendado: use uma subpasta exclusiva, que mantém os arquivos existentes intactos.")
                        .padding(.top, 2)
                }
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Toggle("Autorizo o Mirror a gerenciar esta pasta, ciente de que arquivos que não existem na origem poderão ser excluídos após minha confirmação", isOn: $accepted)
                    .font(.callout)
            } else {
                Text("Reaproveitar a cópia anterior evita copiar tudo de novo. Itens que não existem mais no Mac serão removidos dela.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Toggle("Reaproveitar a cópia anterior", isOn: $accepted)
            }
        }
    }
}

extension Array where Element == DestinationPlan {
    var adoptsOccupiedFolder: Bool { contains { if case .occupied = $0.state { return true }; return false } }
}

// MARK: - Adding folders

/// Fixed state for the debug screen renderer (no service, no device).
struct SheetPreview {
    var option: DestinationOption
    var direct = false
    var plans: [DestinationPlan] = []
    var estimate: SourceEstimate?
    var change: DestinationChangePlan?
    var accepted = false
}

struct AddFoldersDestinationView: View {
    @Environment(AppModel.self) private var model
    var request: AppModel.AddRequest
    var preview: SheetPreview? = nil

    @State private var option: DestinationOption = .mirror
    @State private var direct = false
    @State private var plans: [DestinationPlan] = []
    @State private var planning = true
    @State private var estimate: SourceEstimate?
    @State private var accepted = false
    @State private var loaded = false
    @State private var replanTask: Task<Void, Never>?
    @State private var planID = UUID()
    @State private var plannedChoice: DestinationChoice?

    private var device: DeviceSnapshot? { model.snapshot.device }
    private var rootName: String { device?.rootName ?? "Mirror" }
    private var choice: DestinationChoice { option.choice(rootName: rootName, direct: direct) }
    private var needsConsent: Bool { plans.contains(where: \.needsConsent) }
    private var canConfirm: Bool {
        device?.isConnected == true && (preview != nil || plannedChoice == choice) && !(option == .newFolder("")) && !planning && !plans.isEmpty && plans.allSatisfy { $0.problem == nil } && (!needsConsent || accepted)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    SetupSteps(current: 3)
                    Text(request.paths.count == 1 ? "Onde espelhar esta pasta?" : "Onde espelhar estas \(request.paths.count) pastas?")
                        .font(.system(size: 25, weight: .semibold)).tracking(-0.8)
                        .accessibilityAddTraits(.isHeader)

                    if device?.isConnected != true {
                        WorkspaceEmptyState(title: "Dispositivo indisponível", symbol: "externaldrive.badge.xmark",
                                            message: "Reconecte o dispositivo para revisar o destino.")
                    }

                    if let device, let vol = device.volume {
                        DestinationOptionPicker(option: $option, rootName: rootName, volumePath: vol.path, volumeName: vol.name, sourceName: request.paths.count == 1 ? (request.paths[0] as NSString).lastPathComponent : nil)
                            .disabled(!device.isConnected)
                        if option.isCustom && request.paths.count == 1 {
                            Toggle("Espelhar diretamente nesta pasta (sem criar uma subpasta)", isOn: $direct)
                                .font(.callout)
                        }
                    }

                    Divider()
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Resultado").font(.headline)
                        if planning {
                            ProgressView().controlSize(.small)
                        } else {
                            ForEach(plans) { plan in
                                PlanRow(plan: plan)
                                if let suggestion = plan.suggestion {
                                    Button("Usar uma subpasta exclusiva (recomendado)") {
                                        direct = suggestion.direct
                                        accepted = false
                                    }
                                    .buttonStyle(MirrorButtonStyle(compact: true))
                                }
                            }
                        }
                        if needsConsent { ConsentToggle(plans: plans, accepted: $accepted) }
                    }

                    SpaceLine(estimate: estimate, free: device?.volume?.availableCapacity)

                }
                .workspaceColumn()
            }
            Hairline()
            HStack {
                Spacer()
                Button("Cancelar") { model.addRequest = nil }.keyboardShortcut(.cancelAction).buttonStyle(MirrorButtonStyle())
                Button(plans.adoptsOccupiedFolder ? "Gerenciar esta pasta" : "Iniciar espelhamento") {
                    model.addFolders(request.paths.map { FolderRequest(path: $0, choice: choice, acceptExisting: accepted) })
                    model.addRequest = nil
                }
                .buttonStyle(MirrorPrimaryButtonStyle())
                .keyboardShortcut(plans.adoptsOccupiedFolder ? KeyboardShortcut("g", modifiers: .command) : .defaultAction)
                .disabled(!canConfirm)
            }
            .frame(maxWidth: WorkspaceLayout.width, alignment: .leading)
            .padding(.horizontal, WorkspaceLayout.inset)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(MirrorPalette.canvas)
        .tint(MirrorPalette.accent)
        .onAppear {
            if let p = preview {
                option = p.option; direct = p.direct; plans = p.plans; estimate = p.estimate; accepted = p.accepted; planning = false
                return
            }
            option = .initial(defaultFolder: device?.defaultFolder, rootName: rootName,
                              sourceName: request.paths.count == 1 ? (request.paths[0] as NSString).lastPathComponent : nil)
            loaded = true
            replan()
            model.estimateSources(request.paths) { estimate = $0 }
        }
        .onChange(of: device?.isConnected) { _, _ in replan() }
        .onChange(of: device?.volume?.id) { _, _ in replan() }
        .onChange(of: device?.volume?.path) { _, _ in replan() }
        .onChange(of: option) { _, _ in
            guard loaded else { return }
            if !option.isCustom { direct = false }
            replanTask?.cancel()
            planning = true; accepted = false
            replanTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled else { return }
                replan()
            }
        }
        .onChange(of: direct) { _, _ in replan() }
        .onDisappear { replanTask?.cancel() }
    }

    private func replan() {
        guard loaded else { return }
        let id = UUID()
        planID = id
        plannedChoice = nil
        accepted = false
        let wanted = choice
        let volume = device?.volume
        planning = device?.isConnected == true
        plans = []
        guard planning else { return }
        model.planDestinations(request.paths, wanted) { result in
            guard planID == id, wanted == choice, model.addRequest?.id == request.id,
                  device?.isConnected == true, device?.volume?.id == volume?.id,
                  device?.volume?.path == volume?.path else { return }
            plans = result
            plannedChoice = wanted
            planning = false
        }
    }
}

/// Estimated size against free space. Always labeled as an estimate.
private struct SpaceLine: View {
    var estimate: SourceEstimate?
    var free: Int64?
    var reusing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let e = estimate {
                let size = Fmt.bytes(e.bytes) + (e.complete ? "" : " ou mais")
                Text("Tamanho estimado: \(size) em \(Fmt.count(e.files)) arquivos\(free.map { " · Livre no dispositivo: \(Fmt.bytes($0))" } ?? "")")
                if let free, e.bytes > free, !reusing {
                    Label("O espaço livre parece insuficiente para a primeira cópia.", systemImage: "exclamationmark.triangle.fill")
                        .fontWeight(.semibold).foregroundStyle(MirrorPalette.caution)
                }
            } else {
                Text("Calculando o tamanho…")
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .monospacedDigit()
    }
}

// MARK: - Changing a destination

struct ChangeDestinationSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var folder: FolderSnapshot
    var preview: SheetPreview? = nil

    @State private var option: DestinationOption = .mirror
    @State private var direct = false
    @State private var plan: DestinationChangePlan?
    @State private var planning = true
    @State private var accepted = false
    @State private var reuse = true
    @State private var error: String?
    @State private var loaded = false
    @State private var replanTask: Task<Void, Never>?

    private var device: DeviceSnapshot? { model.snapshot.device }
    private var authorizing: Bool { folder.status == .awaitingAuthorization }
    private var rootName: String { device?.rootName ?? "Mirror" }
    private var choice: DestinationChoice { option.choice(rootName: rootName, direct: direct) }
    private var canConfirm: Bool {
        guard let p = plan?.plan, !planning, option != .newFolder("") else { return false }
        return p.problem == nil && (!p.needsConsent || accepted)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
            VStack(alignment: .leading, spacing: 16) {
            Text(authorizing ? "Autorizar \(folder.name) em \(device?.volume?.name ?? "este dispositivo")" : "Alterar o destino de \(folder.name)")
                .font(.title3.weight(.semibold))
            if authorizing {
                Text("Esta pasta ainda não foi autorizada neste dispositivo. Escolha onde a cópia fica; nada é copiado antes da sua confirmação.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let device, let vol = device.volume {
                DestinationOptionPicker(option: $option, rootName: rootName, volumePath: vol.path, volumeName: vol.name, sourceName: folder.name)
                    .disabled(!device.isConnected)
                if option.isCustom {
                    Toggle("Espelhar diretamente nesta pasta (sem criar uma subpasta)", isOn: $direct).font(.callout)
                }
            }
            Divider()
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 8) {
                if !authorizing {
                    GridRow {
                        Text("Atual").foregroundStyle(.secondary)
                        Text(plan?.oldDisplayPath ?? folder.destinationPath ?? "—").textSelection(.enabled)
                    }
                }
                GridRow {
                    Text("Novo").foregroundStyle(.secondary)
                    if planning { ProgressView().controlSize(.small) } else if let p = plan { PlanRow(plan: p.plan) }
                }
            }
            .font(.callout)
            if let p = plan?.plan, p.needsConsent { ConsentToggle(plans: [p], accepted: $accepted) }
            if let p = plan, p.canReuseCopy {
                Toggle("Reaproveitar a cópia atual (no mesmo dispositivo, sem copiar tudo de novo)", isOn: $reuse).font(.callout)
            }
            if !authorizing {
                Text("A cópia atual será mantida onde está: nada nela será movido nem apagado. O Mirror apenas deixa de atualizá-la.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let p = plan {
                SpaceLine(estimate: SourceEstimate(files: folder.fileCount, bytes: p.sourceBytes, complete: true),
                          free: p.freeBytes, reusing: p.canReuseCopy && reuse)
            }
            if let error { Text(error).font(.caption.weight(.semibold)).foregroundStyle(MirrorPalette.danger) }
            }.padding(WorkspaceLayout.panelInset).frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            HStack {
                Spacer()
                Button("Cancelar") { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(MirrorButtonStyle())
                Button(plan?.plan.needsConsent == true && [plan!.plan].adoptsOccupiedFolder ? "Gerenciar esta pasta" : authorizing ? "Autorizar" : "Mudar destino") {
                    model.changeDestination(folder.id, choice, acceptExisting: accepted, reuseCopy: reuse && plan?.canReuseCopy == true) { e in
                        if let e { error = e } else { dismiss() }
                    }
                }
                .buttonStyle(MirrorPrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
                .disabled(!canConfirm)
            }.padding(.horizontal, WorkspaceLayout.panelInset).padding(.vertical, 14)
        }
        .frame(width: 540, height: 540)
        .background(MirrorPalette.canvas)
        .tint(MirrorPalette.accent)
        .onAppear {
            if let p = preview {
                option = p.option; direct = p.direct; plan = p.change; accepted = p.accepted; planning = false
                return
            }
            option = .initial(defaultFolder: device?.defaultFolder, rootName: rootName, sourceName: folder.name)
            loaded = true
            replan()
        }
        .onChange(of: device?.isConnected) { _, _ in replan() }
        .onChange(of: device?.volume?.id) { _, _ in replan() }
        .onChange(of: option) { _, _ in
            guard loaded else { return }
            if !option.isCustom { direct = false }
            replanTask?.cancel()
            planning = true; accepted = false
            replanTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled else { return }
                replan()
            }
        }
        .onChange(of: direct) { _, _ in replan() }
        .onDisappear { replanTask?.cancel() }
    }

    private func replan() {
        guard loaded else { return }
        planning = true
        accepted = false
        error = nil
        let wanted = choice
        model.planDestinationChange(folder.id, wanted) { result in
            guard wanted == choice else { return }
            plan = result
            if result == nil { error = "Conecte o dispositivo de destino para mudar onde a cópia fica." }
            planning = false
        }
    }
}
