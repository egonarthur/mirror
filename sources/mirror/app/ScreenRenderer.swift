#if DEBUG
import SwiftUI
import MirrorCore

/// Debug-only tool: renders each screen offscreen to PNG with sample data, then exits.
/// `Mirror --render-screens <dir> [light|dark]`. Not compiled into release builds.
@MainActor
enum ScreenRenderer {
    static func runIfRequested() {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "--render-screens"), i + 1 < args.count else { return }
        let dir = args[i + 1]
        do { try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true) }
        catch { fatalError("Diretório de capturas indisponível: \(error)") }
        let uxSamples: Set<String> = ["overview-syncing", "overview-long-file", "overview-synced", "overview-waiting",
                                      "initial-copy", "folders", "devices", "settings", "activity", "paused"]
        let dark = args.contains("dark")
        let requestedSample = args.firstIndex(of: "--sample").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }
        NSApplication.shared.setActivationPolicy(.accessory)
        NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let suffix = dark ? "-dark" : ""
        for (name, snap, section) in samples() {
            if let requestedSample, name != requestedSample { continue }
            if args.contains("--render-ux") && !uxSamples.contains(name) { continue }
            if args.contains("--render-one") && name != "first-use" { continue }
            if args.contains("--render-benchmark") && !["overview-synced", "folders", "activity", "settings"].contains(name) { continue }
            let model = AppModel(fixedSnapshot: snap)
            model.section = section
            model.serviceUnresponsive = name == "service-unresponsive"
            model.previewActivities = name == "activity-empty" ? [] : previewActivities(snapshot: snap)
            if name == "folders" || name == "partial" { model.selectedFolderID = snap.folders.count > 1 ? snap.folders[1].id : snap.folders.first?.id }
            render(RootView().environment(model).frame(width: 1180, height: 780), size: NSSize(width: 1180, height: 780), to: "\(dir)/\(name)\(suffix).png")
        }
        if args.contains("--render-one") || args.contains("--render-benchmark") { exit(0) }
        for (name, snap, section) in samples() {
            if let requestedSample, name != requestedSample { continue }
            if args.contains("--render-ux") && !uxSamples.contains(name) { continue }
            let model = AppModel(fixedSnapshot: snap)
            model.section = section
            model.serviceUnresponsive = name == "service-unresponsive"
            model.previewActivities = name == "activity-empty" ? [] : previewActivities(snapshot: snap)
            render(RootView().environment(model).frame(width: 860, height: 560), size: NSSize(width: 860, height: 560), to: "\(dir)/\(name)-compact\(suffix).png")
        }
        if args.contains("--render-ux") { exit(0) }
        if let requestedSample {
            if ["first-use", "source-added", "initial-disconnected"].contains(requestedSample),
               let sample = samples().first(where: { $0.0 == requestedSample }) {
                render(MenuBarView().environment(AppModel(fixedSnapshot: sample.1)), size: NSSize(width: 300, height: 420),
                       to: "\(dir)/menubar-\(requestedSample)\(suffix).png")
            }
            exit(0)
        }
        let model = AppModel(fixedSnapshot: samples().first { $0.0 == "overview-syncing" }!.1)
        render(MenuBarView().environment(model), size: NSSize(width: 300, height: 360), to: "\(dir)/menubar\(suffix).png")
        let setup = AppModel(fixedSnapshot: samples().first { $0.0 == "multiple-devices" }!.1)
        render(DeviceSetupView().environment(setup), size: NSSize(width: 608, height: 480), to: "\(dir)/device-setup\(suffix).png")
        render(DeviceSetupView().environment(AppModel(fixedSnapshot: .empty)), size: NSSize(width: 608, height: 480), to: "\(dir)/device-setup-empty\(suffix).png")
        let multiModel = AppModel(fixedSnapshot: samples().first { $0.0 == "multiple-devices" }!.1)
        multiModel.section = .devices
        render(RootView().environment(multiModel).frame(width: 980, height: 1050), size: NSSize(width: 980, height: 1050), to: "\(dir)/multiple-devices-tall\(suffix).png")
        renderDestinations(dir: dir, suffix: suffix)
        UserDefaults(suiteName: NSTemporaryDirectory() + "mirror-render-\(getpid())/preferences")?.removePersistentDomain(forName: NSTemporaryDirectory() + "mirror-render-\(getpid())/preferences")
        exit(0)
    }

    private static func render(_ view: some View, size: NSSize, to path: String) {
        let host = NSHostingView(rootView: view
            .environment(\.colorScheme, NSApp.appearance?.name == .darkAqua ? .dark : .light)
            .background(Color(nsColor: .windowBackgroundColor)))
        host.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        window.appearance = NSApp.appearance
        host.wantsLayer = true
        // AppKit-backed Lists need an ordered window to populate their native rows.
        // It stays entirely offscreen and never activates or covers the user's windows.
        window.setFrameOrigin(NSPoint(x: -10000, y: -10000))
        window.orderFront(nil)
        window.displayIfNeeded()
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        host.layoutSubtreeIfNeeded()
        // Draws only this process's fixture view: no screen capture, no other window's content.
        guard let captured = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
            fatalError("Não foi possível desenhar a janela isolada de validação.")
        }
        host.cacheDisplay(in: host.bounds, to: captured)
        do {
            guard let png = captured.representation(using: .png, properties: [:]) else { fatalError("PNG indisponível") }
            try png.write(to: URL(fileURLWithPath: path))
        } catch { fatalError("Falha ao salvar captura: \(error)") }
        window.orderOut(nil)
        print(path)
    }

    /// Fictitious paths only: rendered images never show the real home folder.
    static let sampleHome = "/Users/usuario"
    static let sampleVolume = "/Volumes/SSD Externo"

    // MARK: Destinations (1.0.6): fixed plans, no service, no device.

    private static func renderDestinations(dir: String, suffix: String) {
        var snap = samples().first { $0.0 == "overview-syncing" }!.1
        let vol = sampleVolume
        snap.device?.storage = StorageSummary(capacity: 1_000_000_000_000, free: 388_000_000_000, managedEstimate: 171_000_000_000,
                                              otherEstimate: 441_000_000_000, sourcesBytes: 205_000_000_000, pendingEstimate: 34_000_000_000)
        let src = sampleHome + "/Projetos"
        func plan(_ rel: String, _ state: DestinationPlan.State, suggestion: DestinationChoice? = nil) -> DestinationPlan {
            DestinationPlan(sourcePath: src, relativePath: rel, displayPath: vol + "/" + rel, state: state, suggestion: suggestion)
        }
        let estimate = SourceEstimate(files: 96_120, bytes: 18_500_000_000, complete: true)
        let request = AppModel.AddRequest(paths: [src])
        var flatPlan = plan("", .willCreate)
        flatPlan.contentsAtVolumeRoot = true
        let adds: [(String, SheetPreview)] = [
            ("add-flat-root", SheetPreview(option: .flatRoot, plans: [flatPlan], estimate: estimate)),
            ("add-new-folder", SheetPreview(option: .newFolder("Projetos"), plans: [plan("Projetos", .willCreate)], estimate: estimate)),
            ("add-mirror", SheetPreview(option: .mirror, plans: [plan("Mirror/Projetos", .willCreate)], estimate: estimate)),
            ("add-root", SheetPreview(option: .root, plans: [plan("Projetos", .willCreate)], estimate: estimate)),
            ("add-custom", SheetPreview(option: .custom("Backup Mac"), plans: [plan("Backup Mac/Projetos", .willCreate)], estimate: estimate)),
            ("add-custom-created-empty", SheetPreview(option: .custom("Backup Mac/Projetos"), direct: true,
                                                      plans: [plan("Backup Mac/Projetos", .empty)], estimate: estimate)),
            ("add-occupied", SheetPreview(option: .custom("Backup Mac"), direct: true,
                                          plans: [plan("Backup Mac", .occupied(items: 12), suggestion: DestinationChoice(base: "Backup Mac"))], estimate: estimate)),
            ("add-occupied-accepted", SheetPreview(option: .custom("Backup Mac"), direct: true,
                                                   plans: [plan("Backup Mac", .occupied(items: 12), suggestion: DestinationChoice(base: "Backup Mac"))],
                                                   estimate: estimate, accepted: true)),
            ("add-conflict", SheetPreview(option: .custom("Fotos"), direct: true, plans: [plan("Fotos", .invalid("Esse destino já é usado por Fotos."))], estimate: estimate)),
            ("add-no-space", SheetPreview(option: .root, plans: [plan("Projetos", .willCreate)],
                                          estimate: SourceEstimate(files: 96_120, bytes: 700_000_000_000, complete: false))),
        ]
        var addSnapshot = snap
        addSnapshot.folders = []
        addSnapshot.overall = .noFolders
        addSnapshot.progress = nil
        for (name, preview) in adds {
            let model = AppModel(fixedSnapshot: addSnapshot)
            model.addRequest = request
            render(RootView(destinationPreview: preview).environment(model).frame(width: 980, height: 680),
                   size: NSSize(width: 980, height: 680), to: "\(dir)/\(name)\(suffix).png")
            if name == "add-new-folder" || name == "add-flat-root" {
                render(RootView(destinationPreview: preview).environment(model).frame(width: 760, height: 520),
                       size: NSSize(width: 760, height: 520), to: "\(dir)/\(name)-compact\(suffix).png")
            }
        }
        let folder = snap.folders[1]
        let change = DestinationChangePlan(plan: plan("Backup Mac/Projetos", .willCreate), oldDisplayPath: vol + "/Mirror/Projetos",
                                           canReuseCopy: true, sourceBytes: 18_500_000_000, freeBytes: 388_000_000_000)
        render(ChangeDestinationSheet(folder: folder, preview: SheetPreview(option: .custom("Backup Mac"), change: change))
                .environment(AppModel(fixedSnapshot: snap)), size: NSSize(width: 540, height: 540), to: "\(dir)/change-destination\(suffix).png")
        var pending = folder
        pending.status = .awaitingAuthorization
        let authorize = DestinationChangePlan(plan: plan("Mirror/Projetos", .willCreate), oldDisplayPath: "", canReuseCopy: false,
                                              sourceBytes: 18_500_000_000, freeBytes: 388_000_000_000)
        render(ChangeDestinationSheet(folder: pending, preview: SheetPreview(option: .mirror, change: authorize))
                .environment(AppModel(fixedSnapshot: snap)), size: NSSize(width: 540, height: 540), to: "\(dir)/authorize-device\(suffix).png")

        // Overview and folders: custom destinations, a first copy in progress, a folder awaiting authorization,
        // a replaced destination.
        var decisions = snap
        decisions.overall = .attention
        decisions.message = "Autorize as pastas neste dispositivo: nada é copiado para ele antes disso."
        decisions.folders[0].destinationPath = vol + "/Documents"
        decisions.folders[1].status = .awaitingAuthorization
        decisions.folders[1].destinationPath = nil
        decisions.device?.defaultFolder = "Backup Mac"
        decisions.folders[1].statusDetail = "Escolha onde ela fica neste dispositivo. Nada é copiado para ele antes disso."
        decisions.folders[2].destinationPath = vol + "/Backup Mac/Fotos"
        decisions.folders[2].destinationReplaced = true
        decisions.folders[2].status = .attention
        for (name, section, height) in [("overview-destinations", AppSection.overview, 760.0), ("folders-destinations", .folders, 760),
                                        ("settings-destinations", .settings, 1500)] {
            let model = AppModel(fixedSnapshot: decisions)
            model.section = section
            render(RootView().environment(model).frame(width: 980, height: height), size: NSSize(width: 980, height: height), to: "\(dir)/\(name)\(suffix).png")
        }
    }

    private static func previewActivities(snapshot: StatusSnapshot) -> [ActivityEntry] {
        [ActivityEntry(id: 4, kind: .syncCompleted, result: .completed, folderName: "Projetos", message: "24 arquivos sincronizados em Projetos."),
         ActivityEntry(id: 3, kind: .copied, result: .completed, folderName: "Projetos", fileName: "Relatório.pdf", message: "Relatório.pdf foi copiado."),
         ActivityEntry(id: 2, timestamp: Date().addingTimeInterval(-3600), kind: .deviceConnected, result: .info, message: "SSD Externo conectado."),
         ActivityEntry(id: 1, timestamp: Date().addingTimeInterval(-86400), kind: .deviceDisconnected, result: .info, message: "SSD Externo ejetado. Aguardando reconexão.")]
    }

    private static func samples() -> [(String, StatusSnapshot, AppSection)] {
        let vol = VolumeInfo(path: sampleVolume, name: "SSD Externo", uuid: "00000000-0000-4000-8000-000000000001",
                             totalCapacity: 1_000_000_000_000, availableCapacity: 612_000_000_000, fileSystemType: "apfs",
                             fileSystemDescription: "APFS", isReadOnly: false, isInternal: false, isRemovable: true,
                             isCaseSensitive: false, deviceID: 1)
        let home = sampleHome
        func folder(_ name: String, _ status: FolderStatus, files: Int, bytes: Int64, issues: Int = 0, excl: [String] = []) -> FolderSnapshot {
            FolderSnapshot(id: UUID(), name: name, sourcePath: "\(home)/\(name)", destinationPath: "/Volumes/SSD Externo/Mirror/\(name)",
                           exclusions: excl, status: status, statusDetail: status == .attention ? "1 item(ns) precisam de atenção." : nil,
                           fileCount: files, totalBytes: bytes, lastSuccess: Date().addingTimeInterval(-120), initialDone: true,
                           isPaused: status == .paused, issueCount: issues, heldDeletion: nil, sourceReplaced: false)
        }
        let folders = [folder("Documents", .synced, files: 18_432, bytes: 42_000_000_000),
                       folder("Projetos", .syncing, files: 96_120, bytes: 18_500_000_000, excl: ["node_modules/", ".cache/"]),
                       folder("Fotos", .attention, files: 7_204, bytes: 120_000_000_000, issues: 1)]
        let issue = MirrorCore.Issue(folderID: folders[2].id, relativePath: "2026/Viagem/IMG_0042.HEIC", kind: .incompatible,
                                     message: "O nome contém caracteres não aceitos pelo formato do dispositivo.", errno: EINVAL,
                                     attempts: 1, firstSeen: Date(), lastAttempt: Date(), nextRetry: nil)
        var device = DeviceSnapshot(name: "SSD Externo", isConnected: true, volume: vol, problem: nil, rootPath: "/Volumes/SSD Externo/Mirror")
        device.storage = StorageSummary(capacity: vol.totalCapacity, free: vol.availableCapacity, managedEstimate: 171_000_000_000,
                                        otherEstimate: 217_000_000_000, sourcesBytes: 180_500_000_000, pendingEstimate: 9_500_000_000)
        let syncing = StatusSnapshot(overall: .syncing, message: "Copiando alterações para o dispositivo.", device: device, folders: folders.map { var f = $0; if f.name == "Fotos" { f.status = .synced; f.statusDetail = nil; f.issueCount = 0 }; return f },
                                     issues: [], progress: ProgressSnapshot(folderName: "Projetos", phase: .copying, currentItem: "Apresentação final.key",
                                                                                 currentItemFraction: 0.42, itemsDone: 32, bytesDone: 1_200_000_000),
                                     lastSuccessfulSync: Date().addingTimeInterval(-60), pendingOperations: 3, isPaused: false, syncedFileCount: 121_756,
                                     availableVolumes: [vol], spaceExhausted: false, auditRunning: false, lastAudit: Date().addingTimeInterval(-3 * 86400), startupWarning: nil)
        var secondVolume = vol
        secondVolume.uuid = "00000000-0000-4000-8000-000000000002"
        secondVolume.path = "/Volumes/Arquivo externo"
        secondVolume.name = "Arquivo externo"
        secondVolume.totalCapacity = 128_000_000_000
        secondVolume.availableCapacity = 40_000_000_000
        var synced = syncing
        synced.device?.storage?.pendingEstimate = 0
        synced.overall = .synced; synced.message = "Seus arquivos estão espelhados no dispositivo."; synced.progress = nil; synced.issues = []; synced.pendingOperations = 0
        synced.folders = folders.map { var f = $0; f.status = .synced; f.statusDetail = nil; return f }
        var unresponsive = syncing
        unresponsive.overall = .attention
        unresponsive.message = "O Mirror não está respondendo. O estado exibido pode estar desatualizado."
        var waiting = synced
        waiting.overall = .waitingDevice; waiting.message = "Dispositivo desconectado. A sincronização será retomada automaticamente."
        waiting.device?.isConnected = false
        waiting.folders = waiting.folders.map { var f = $0; f.status = .waitingDevice; return f }
        var empty = StatusSnapshot.empty
        empty.overall = .notConfigured; empty.message = "Escolha um dispositivo externo para começar."
        var connectedSetup = empty
        connectedSetup.availableVolumes = [vol, secondVolume]
        var readOnly = secondVolume
        readOnly.name = "Instalador"
        readOnly.path = "/Volumes/Instalador"
        readOnly.isReadOnly = true
        readOnly.isDiskImage = true
        var unselected = empty
        unselected.availableVolumes = [readOnly, vol]
        connectedSetup.availableVolumes = [vol, secondVolume, readOnly]
        var sourceAdded = empty
        var source = folders[0]
        source.status = .waitingDevice; source.destinationPath = nil; source.fileCount = 0; source.totalBytes = 0
        source.lastSuccess = nil; source.initialDone = false
        sourceAdded.folders = [source]
        var initialDisconnected = empty
        initialDisconnected.device = device
        initialDisconnected.overall = .waitingDevice
        initialDisconnected.message = "Dispositivo desconectado. A sincronização será retomada automaticamente."
        initialDisconnected.device?.isConnected = false
        var attention = syncing
        attention.overall = .attention; attention.message = "Alguns arquivos precisam da sua atenção. Os demais continuam sendo sincronizados."
        attention.folders = folders; attention.issues = [issue]
        var noFolders = synced
        noFolders.folders = []; noFolders.overall = .noFolders; noFolders.syncedFileCount = 0; noFolders.lastSuccessfulSync = nil
        noFolders.device?.storage = StorageSummary(capacity: vol.totalCapacity, free: vol.availableCapacity, managedEstimate: 0,
                                                   otherEstimate: vol.usedCapacity, sourcesBytes: 0, pendingEstimate: 0)
        noFolders.message = "Escolha as pastas do Mac que deseja espelhar."
        var paused = synced
        paused.isPaused = true; paused.overall = .paused; paused.message = "Nenhuma alteração será copiada até você retomar."
        var ejected = waiting; ejected.deviceEjected = true
        var longNames = syncing
        longNames.folders[0].name = "Documentos de projetos e relatórios de acompanhamento do planejamento anual"
        longNames.folders[0].sourcePath = sampleHome + "/" + longNames.folders[0].name
        longNames.folders[0].relativeDestination = "Backup do computador/Planejamento e documentação/Relatórios anuais"
        var full = syncing
        full.device?.volume?.totalCapacity = 128_000_000_000
        full.device?.volume?.availableCapacity = 1_000_000
        full.progress = nil
        full.folders = full.folders.map { var f = $0; f.status = .pending; return f }
        full.spaceExhausted = true; full.overall = .attention; full.message = "O dispositivo está sem espaço disponível."
        full.device?.storage = StorageSummary(capacity: 128_000_000_000, free: 1_000_000, managedEstimate: 90_000_000_000, otherEstimate: 37_999_000_000, sourcesBytes: 140_000_000_000, pendingEstimate: 50_000_000_000)
        var longFile = syncing
        longFile.progress?.currentItem = String(repeating: "Apresentação de projetos — ", count: 8) + "final.key"
        var firstCopy = syncing
        firstCopy.overall = .initialCopy; firstCopy.message = "Copiando os arquivos pela primeira vez."
        firstCopy.lastSuccessfulSync = nil; firstCopy.syncedFileCount = 0
        firstCopy.folders = firstCopy.folders.enumerated().map { index, folder in
            var f = folder; f.initialDone = false; f.lastSuccess = nil; f.fileCount = 0; f.totalBytes = 0
            f.status = index == 1 ? .initialCopy : .pending
            return f
        }
        firstCopy.device?.storage = StorageSummary(capacity: vol.totalCapacity, free: vol.availableCapacity, managedEstimate: 54_800_000_000,
                                                   otherEstimate: 333_200_000_000, sourcesBytes: 180_500_000_000, pendingEstimate: 125_700_000_000)
        firstCopy.device?.storage?.firstCopies = [
            firstCopy.folders[0].id: .init(copied: 42_000_000_000, total: 42_000_000_000),
            firstCopy.folders[1].id: .init(copied: 12_800_000_000, total: 18_500_000_000),
            firstCopy.folders[2].id: .init(copied: 0, total: 120_000_000_000)]
        firstCopy.progress?.bytesInFlight = 300_000_000
        var waitingFile = synced
        waitingFile.overall = .waitingFile; waitingFile.message = "Aguardando o arquivo terminar de ser salvo."
        waitingFile.folders[0].status = .waitingFile; waitingFile.folders[0].issueCount = 1; waitingFile.pendingOperations = 1
        waitingFile.issues = [MirrorCore.Issue(folderID: folders[0].id, relativePath: "Relatório em edição.pdf", kind: .busy,
                                               message: "Aguardando o arquivo terminar de ser salvo.", errno: EBUSY, attempts: 1,
                                               firstSeen: Date(), lastAttempt: Date(), nextRetry: Date().addingTimeInterval(5))]
        var partial = waitingFile
        partial.overall = .partial; partial.message = "Alguns arquivos estão temporariamente indisponíveis. Tentaremos novamente."
        partial.folders[0].status = .partial
        partial.issues[0].kind = .notMaterialized; partial.issues[0].message = "O arquivo ainda não foi baixado no Mac. A cópia anterior foi preservada."
        var preparing = synced
        preparing.overall = .preparing; preparing.message = "Verificando as pastas."; preparing.pendingOperations = 2
        preparing.folders[0].status = .pending
        var multiple = syncing
        multiple.availableVolumes.append(secondVolume)
        // A folder held by continuous changes while another one syncs: its own notice (1.6.2).
        var changingOther = syncing
        changingOther.folders[0].status = .changing
        changingOther.folders[0].statusDetail = "Está sendo alterada sem parar, por isso não está sendo sincronizada. Será sincronizada quando as alterações pararem. Próxima verificação às 12:30."
        var changingOnly = synced
        changingOnly.folders[0].status = .changing
        changingOnly.folders[0].statusDetail = changingOther.folders[0].statusDetail
        changingOnly.overall = .changing
        changingOnly.message = "A pasta Documents está sendo alterada sem parar, por isso não está sendo sincronizada agora. Ela será sincronizada quando as alterações pararem."
        // ExFAT with 128 KB blocks and many small files: the format advice (1.6.1).
        var wasteful = synced
        wasteful.device?.volume?.fileSystemType = "exfat"
        wasteful.device?.volume?.fileSystemDescription = "ExFAT"
        wasteful.device?.volume?.allocationUnit = 131_072
        wasteful.device?.volume?.totalCapacity = 512_000_000_000
        wasteful.device?.volume?.availableCapacity = 277_000_000_000
        wasteful.folders = [folder("Projetos", .synced, files: 1_188_541, bytes: 77_100_000_000)]
        wasteful.folders[0].destinationEstimate = 231_500_000_000
        wasteful.device?.storage = StorageSummary(capacity: 512_000_000_000, free: 277_000_000_000, managedEstimate: 231_500_000_000,
                                                  otherEstimate: 3_500_000_000, sourcesBytes: 77_100_000_000, pendingEstimate: 0)
        return [("setup-connected", connectedSetup, .overview), ("service-unresponsive", unresponsive, .overview), ("devices-unselected", unselected, .devices), ("devices-empty", empty, .devices), ("source-added", sourceAdded, .overview), ("source-added-folders", sourceAdded, .folders), ("initial-disconnected", initialDisconnected, .overview), ("initial-copy", firstCopy, .overview), ("waiting-file", waitingFile, .overview), ("partial", partial, .folders),
                ("reconnected", preparing, .overview), ("folders-empty", noFolders, .folders), ("activity-empty", synced, .activity), ("attention", attention, .overview), ("multiple-devices", multiple, .devices), ("first-use", empty, .overview), ("no-folders", noFolders, .overview), ("paused", paused, .overview),
                ("ejected", ejected, .devices), ("long-names", longNames, .folders), ("no-space", full, .overview), ("overview-syncing", syncing, .overview),
                ("overview-long-file", longFile, .overview), ("overview-synced", synced, .overview), ("overview-waiting", waiting, .overview),
                ("devices", syncing, .devices), ("devices-wasteful-format", wasteful, .devices), ("changing-other-syncing", changingOther, .overview), ("changing-only", changingOnly, .overview), ("changing-folders", changingOnly, .folders), ("folders", syncing, .folders), ("activity", synced, .activity), ("settings", synced, .settings)]
    }
}
#endif
