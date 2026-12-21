import Foundation
import Testing
import MirrorCore
import MirrorPresentation

@Suite("Painel central da visão geral")
struct OverviewTests {
    let folderID = UUID()

    func snapshot(_ overall: OverallStatus = .synced, connected: Bool = true) -> StatusSnapshot {
        var snap = StatusSnapshot.empty
        snap.overall = overall
        snap.syncedFileCount = 42
        var device = DeviceSnapshot(name: "Teste", isConnected: connected, volume: nil, problem: nil, rootPath: nil)
        if connected {
            device.storage = StorageSummary(capacity: 1000, free: 500, managedEstimate: 100, otherEstimate: 400,
                                            sourcesBytes: 100, pendingEstimate: 0)
        }
        snap.device = device
        snap.folders = [FolderSnapshot(id: folderID, name: "Projetos", sourcePath: "/fixture/Projetos", destinationPath: "/Volumes/Teste/Projetos",
                                       exclusions: [], status: .synced, statusDetail: nil, fileCount: 42, totalBytes: 100,
                                       lastSuccess: nil, initialDone: true, isPaused: false, issueCount: 0, heldDeletion: nil, sourceReplaced: false)]
        return snap
    }

    @Test("Transição do contador acompanha a frequência sem piscar nem atrasar")
    func duration() {
        #expect(Presentation.counterDuration(interval: 0.01) == 0.1)
        #expect(Presentation.counterDuration(interval: 0.25) == 0.2)
        #expect(Presentation.counterDuration(interval: 30) == 0.3)
    }

    @Test("A marca de conclusão exige confirmação, mesmo com estimativa de 100%")
    func completion() {
        #expect(!Presentation.Meter.firstCopy(copied: 100, total: 100).isComplete)
        #expect(!Presentation.Meter.transfer(items: 100, bytes: 0).isComplete)
        #expect(!Presentation.Meter.unknown.isComplete)
        #expect(Presentation.meter(snapshot()).isComplete)
        #expect(!Presentation.meter(snapshot(.paused)).isComplete)
        #expect(!Presentation.meter(snapshot(.synced, connected: false)).isComplete)
    }

    @Test("Percentual só quando o total é conhecido")
    func meter() {
        var snap = snapshot(.initialCopy)
        snap.device?.storage?.firstCopies = [folderID: .init(copied: 25, total: 100)]
        snap.progress = ProgressSnapshot(folderName: "Projetos", phase: .copying, currentItem: nil, currentItemFraction: nil, itemsDone: 3, bytesDone: 20)
        #expect(Presentation.meter(snap) == .firstCopy(copied: 25, total: 100))
        #expect(Presentation.meter(snap).fraction == 0.25)

        snap.device?.storage?.firstCopies = [:]
        snap.overall = .syncing
        snap.progress?.bytesInFlight = 5
        #expect(Presentation.meter(snap) == .transfer(items: 3, bytes: 25))
        #expect(Presentation.meter(snap).fraction == nil)

        snap.progress = nil; snap.overall = .synced
        #expect(Presentation.meter(snap) == .complete(files: 42))
    }

    @Test("Pausa e pendências não aparecem como 100%")
    func incomplete() {
        for status in [OverallStatus.paused, .partial, .waitingFile, .preparing, .attention] {
            #expect(Presentation.meter(snapshot(status)).fraction == nil)
        }
        var snap = snapshot()
        snap.folders[0].status = .paused
        snap.folders[0].isPaused = true
        #expect(Presentation.meter(snap).fraction == nil)
        #expect(Presentation.heroTitle(snap) != "Tudo sincronizado")
    }

    @Test("Dispositivo ausente nunca aparece como cópia completa")
    func absentDevice() {
        let snap = snapshot(.waitingDevice, connected: false)
        #expect(Presentation.meter(snap) == .unknown)
        #expect(Presentation.primaryAction(snap) == .showDevice)
        #expect(Presentation.heroTitle(snap) == "Teste desconectado")
        var ejected = snap
        ejected.deviceEjected = true
        #expect(Presentation.heroTitle(ejected) == "Teste ejetado")
    }

    @Test("Ação principal acompanha o estado")
    func actions() {
        #expect(Presentation.primaryAction(snapshot(.syncing)) == .pause)
        #expect(Presentation.primaryAction(snapshot(.synced)) == .syncNow)
        var paused = snapshot(.paused)
        paused.isPaused = true
        #expect(Presentation.primaryAction(paused) == .resume)
        var empty = snapshot()
        empty.folders = []
        #expect(Presentation.primaryAction(empty) == nil)
    }

    @Test("Progresso da pasta e tempo restante")
    func folderAndTime() {
        var snap = snapshot(.initialCopy)
        snap.device?.storage?.firstCopies = [folderID: .init(copied: 50, total: 200)]
        #expect(Presentation.folderFraction(snap.folders[0], storage: snap.device?.storage) == 0.25)
        #expect(Presentation.folderFraction(snap.folders[0], storage: nil) == 1)
        #expect(Presentation.secondsRemaining(snap, bytesPerSecond: nil) == nil)
        #expect(Presentation.secondsRemaining(snap, bytesPerSecond: 10) == nil) // rate below the floor is noise
        snap.device?.storage?.firstCopies = [folderID: .init(copied: 0, total: 1_024_000)]
        #expect(Presentation.secondsRemaining(snap, bytesPerSecond: 2048) == 500)
        #expect(Presentation.durationText(30) == "menos de 1 min")
        #expect(Presentation.durationText(724) == "12 min 04 s")
        #expect(Presentation.durationText(3900) == "1 h 05 min")
    }

    @Test("Velocidade medida recomeça quando muda a tarefa")
    func rate() {
        var rate = TransferRate()
        rate.record(job: "a", bytes: 0, at: 0)
        rate.record(job: "a", bytes: 100, at: 0.5)
        #expect(rate.bytesPerSecond == nil)
        rate.record(job: "a", bytes: 200, at: 2)
        #expect(rate.bytesPerSecond == 100)
        rate.record(job: "b", bytes: 0, at: 3)
        #expect(rate.bytesPerSecond == 100)
        rate.record(job: "b", bytes: 300, at: 4)
        #expect(rate.bytesPerSecond == 100 * 0.6 + 300 * 0.4)
        rate.record(job: nil, bytes: 0, at: 5)
        #expect(rate.bytesPerSecond == nil)
    }
}
