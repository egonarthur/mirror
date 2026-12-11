import Foundation
import Testing
import MirrorCore
import MirrorPresentation

@Suite("Apresentação dos estados do motor")
struct PresentationTests {
    func folder(status: FolderStatus = .synced, destination: String? = "/Volumes/Teste/Backup/Projetos") -> FolderSnapshot {
        FolderSnapshot(id: UUID(), name: "Projetos", sourcePath: "/fixture/Projetos", destinationPath: destination,
                       exclusions: [], status: status, statusDetail: nil, fileCount: 1, totalBytes: 100,
                       lastSuccess: nil, initialDone: true, isPaused: false, issueCount: 0, heldDeletion: nil, sourceReplaced: false)
    }

    func connected() -> StatusSnapshot {
        var snapshot = StatusSnapshot.empty
        snapshot.device = DeviceSnapshot(name: "Teste", isConnected: true, volume: nil, problem: nil, rootPath: nil)
        snapshot.folders = [folder()]
        return snapshot
    }

    @Test("Conexão, pausa e autorização condicionam os comandos")
    func commands() {
        var snap = connected()
        #expect(Presentation.canSync(snap))
        snap.isPaused = true
        #expect(!Presentation.canSync(snap))
        snap.isPaused = false; snap.device?.isConnected = false
        #expect(!Presentation.canSync(snap))
        snap.device?.isConnected = true; snap.folders[0].status = .awaitingAuthorization
        #expect(!Presentation.canSync(snap))
        snap.folders[0].status = .synced; snap.folders[0].isPaused = true
        #expect(!Presentation.canSync(snap))
        snap.folders = []
        #expect(!Presentation.canSync(snap))
    }

    @Test("Problema de identidade não aparece como simples desconexão")
    func connection() {
        var snap = connected()
        #expect(Presentation.connectionLabel(snap) == "Conectado")
        snap.device?.isConnected = false
        #expect(Presentation.connectionLabel(snap).contains("Desconectado"))
        snap.deviceEjected = true
        #expect(Presentation.connectionLabel(snap).contains("Ejetado"))
        snap.device?.problem = .identityUncertain
        #expect(Presentation.connectionLabel(snap) == "Verificação necessária")
        snap.device = nil
        #expect(Presentation.connectionLabel(snap) == "Nenhum dispositivo selecionado")
    }

    @Test("Destino curto preserva hierarquia e não usa prefixos parecidos")
    func destinations() {
        var f = folder()
        #expect(Presentation.destinationLabel(f, volumePath: "/Volumes/Teste") == "Backup/Projetos")
        #expect(Presentation.destinationLabel(f, volumePath: "/Volumes/Tes") == "Projetos")
        f.relativeDestination = "Outro destino/Projetos"
        #expect(Presentation.destinationLabel(f, volumePath: nil) == "Outro destino/Projetos")
        f.destinationPath = nil
        #expect(Presentation.destinationLabel(f, volumePath: nil) == "Destino ainda não autorizado")
    }

    @Test("Barra permanece dentro da capacidade mesmo com estimativas de instantes diferentes")
    func storage() {
        for capacity: Int64 in [0, -1, 1, 128_000_000_000, Int64.max] {
            for managed: Int64 in [-100, 0, 90_000_000_000, Int64.max] {
                let f = Presentation.storageFractions(capacity: capacity, managed: managed, other: Int64.max)
                #expect(f.mirror >= 0 && f.other >= 0)
                #expect(f.mirror + f.other <= 1)
                #expect(f.mirror.isFinite && f.other.isFinite)
            }
        }
    }

    @Test("Toda situação incompleta mantém o título real, mesmo com sucesso anterior")
    func honestStates() {
        var snap = connected()
        snap.lastSuccessfulSync = Date()
        for status in [OverallStatus.initialCopy, .syncing, .preparing, .waitingFile, .partial, .attention, .paused, .critical] {
            snap.overall = status
            #expect(snap.title == status.title)
            #expect(snap.title != OverallStatus.synced.title)
        }
    }
}
