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
        let dark = args.contains("dark")
        NSApplication.shared.setActivationPolicy(.prohibited)
        NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let suffix = dark ? "-dark" : ""
        for (name, snap, section) in samples() {
            let model = AppModel(fixedSnapshot: snap)
            model.section = section
            render(RootView().environment(model).frame(width: 980, height: 680), size: NSSize(width: 980, height: 680), to: "\(dir)/\(name)\(suffix).png")
        }
        let model = AppModel(fixedSnapshot: samples()[0].1)
        render(MenuBarView().environment(model), size: NSSize(width: 300, height: 360), to: "\(dir)/menubar\(suffix).png")
        let setup = AppModel(fixedSnapshot: samples()[0].1)
        render(DeviceSetupView().environment(setup), size: NSSize(width: 560, height: 420), to: "\(dir)/device-setup\(suffix).png")
        renderDestinations(dir: dir, suffix: suffix)
        exit(0)
    }

    private static func render(_ view: some View, size: NSSize, to path: String) {
        let host = NSHostingView(rootView: view)
        host.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        print(path)
    }

    /// Fictitious paths only: rendered images never show the real home folder.
    static let sampleHome = "/Users/usuario"
    static let sampleVolume = "/Volumes/SSD Externo"

    // MARK: Destinations (1.0.6): fixed plans, no service, no device.

    private static func renderDestinations(dir: String, suffix: String) {
        var snap = samples()[1].1
        let vol = sampleVolume
        snap.device?.storage = StorageSummary(capacity: 1_000_000_000_000, free: 388_000_000_000, managedEstimate: 171_000_000_000,
                                              otherEstimate: 441_000_000_000, sourcesBytes: 205_000_000_000, pendingEstimate: 34_000_000_000)
        let src = sampleHome + "/Projetos"
        func plan(_ rel: String, _ state: DestinationPlan.State, suggestion: DestinationChoice? = nil) -> DestinationPlan {
            DestinationPlan(sourcePath: src, relativePath: rel, displayPath: vol + "/" + rel, state: state, suggestion: suggestion)
        }
        let estimate = SourceEstimate(files: 96_120, bytes: 18_500_000_000, complete: true)
        let request = AppModel.AddRequest(paths: [src])
        let adds: [(String, SheetPreview)] = [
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
        for (name, preview) in adds {
            let model = AppModel(fixedSnapshot: snap)
            render(AddFoldersSheet(request: request, preview: preview).environment(model), size: NSSize(width: 520, height: 640),
                   to: "\(dir)/\(name)\(suffix).png")
        }
        let folder = snap.folders[1]
        let change = DestinationChangePlan(plan: plan("Backup Mac/Projetos", .willCreate), oldDisplayPath: vol + "/Mirror/Projetos",
                                           canReuseCopy: true, sourceBytes: 18_500_000_000, freeBytes: 388_000_000_000)
        render(ChangeDestinationSheet(folder: folder, preview: SheetPreview(option: .custom("Backup Mac"), change: change))
                .environment(AppModel(fixedSnapshot: snap)), size: NSSize(width: 540, height: 560), to: "\(dir)/change-destination\(suffix).png")
        var pending = folder
        pending.status = .awaitingAuthorization
        let authorize = DestinationChangePlan(plan: plan("Mirror/Projetos", .willCreate), oldDisplayPath: "", canReuseCopy: false,
                                              sourceBytes: 18_500_000_000, freeBytes: 388_000_000_000)
        render(ChangeDestinationSheet(folder: pending, preview: SheetPreview(option: .mirror, change: authorize))
                .environment(AppModel(fixedSnapshot: snap)), size: NSSize(width: 540, height: 520), to: "\(dir)/authorize-device\(suffix).png")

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
        let device = DeviceSnapshot(name: "SSD Externo", isConnected: true, volume: vol, problem: nil, rootPath: "/Volumes/SSD Externo/Mirror")
        let syncing = StatusSnapshot(overall: .syncing, message: "Copiando alterações para o dispositivo.", device: device, folders: folders,
                                     issues: [issue], progress: ProgressSnapshot(folderName: "Projetos", phase: .copying, currentItem: "Apresentação final.key",
                                                                                 currentItemFraction: 0.42, itemsDone: 32, bytesDone: 1_200_000_000),
                                     lastSuccessfulSync: Date().addingTimeInterval(-60), pendingOperations: 3, isPaused: false, syncedFileCount: 121_756,
                                     availableVolumes: [vol], spaceExhausted: false, auditRunning: false, lastAudit: Date().addingTimeInterval(-3 * 86400), startupWarning: nil)
        var synced = syncing
        synced.overall = .synced; synced.message = "Seus arquivos estão espelhados no dispositivo."; synced.progress = nil; synced.issues = []; synced.pendingOperations = 0
        synced.folders = folders.map { var f = $0; f.status = .synced; f.statusDetail = nil; return f }
        var waiting = synced
        waiting.overall = .waitingDevice; waiting.message = "Dispositivo desconectado. A sincronização será retomada automaticamente."
        waiting.device?.isConnected = false
        waiting.folders = waiting.folders.map { var f = $0; f.status = .waitingDevice; return f }
        return [("overview-syncing", syncing, .overview), ("overview-synced", synced, .overview), ("overview-waiting", waiting, .overview),
                ("folders", syncing, .folders), ("activity", synced, .activity), ("settings", synced, .settings)]
    }
}
#endif
