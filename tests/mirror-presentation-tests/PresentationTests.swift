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

    @Test("Espera e espaço insuficiente aparecem uma vez, sem encobrir falhas de identidade")
    func conciseOperationalStates() {
        var snap = connected()
        snap.overall = .waitingFile
        #expect(Presentation.statusTitle(snap) == "Aguardando o arquivo terminar de ser salvo")
        #expect(Presentation.statusSubtitle(snap) == nil)
        snap.overall = .attention
        snap.spaceExhausted = true
        #expect(Presentation.statusTitle(snap) == "Espaço insuficiente")
        #expect(Presentation.statusSubtitle(snap) == nil)
        snap.device?.problem = .identityUncertain
        snap.overall = .critical
        snap.message = "Identidade do dispositivo não confirmada."
        #expect(Presentation.statusTitle(snap) == snap.title)
        #expect(Presentation.statusSubtitle(snap) == snap.message)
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

    @Test("1.6.2: pasta em alteração contínua ganha aviso próprio quando outro estado ocupa o painel")
    func changingOutsideHero() {
        var snap = connected()
        snap.folders = [folder(status: .changing), folder(status: .syncing)]
        snap.overall = .syncing
        #expect(Presentation.changingOutsideHero(snap).count == 1)
        snap.overall = .changing
        #expect(Presentation.changingOutsideHero(snap).isEmpty, "o painel principal já diz")
        snap.overall = .syncing
        snap.folders[0].isPaused = true
        #expect(Presentation.changingOutsideHero(snap).isEmpty, "pasta pausada não está sendo segurada")
    }
}

@Suite("Configuração começa pelo dispositivo")
struct SourceFirstPresentationTests {
    @Test("Dispositivo antes da origem; desconexão real continua visível após configurar")
    func sourceBeforeConnection() {
        var snap = StatusSnapshot.empty
        snap.overall = .notConfigured
        #expect(Presentation.setupStep(snap) == .destination)
        #expect(Presentation.statusTitle(snap) == "Selecione o dispositivo externo")
        #expect(Presentation.menuBarSymbol(snap) == "externaldrive.badge.plus")
        snap.device = DeviceSnapshot(name: "Teste", isConnected: false, volume: nil, problem: nil, rootPath: nil)
        snap.overall = .waitingDevice
        #expect(Presentation.setupStep(snap) == .destination)
        snap.device?.isConnected = true
        #expect(Presentation.setupStep(snap) == .source)
        snap.device?.isConnected = false
        #expect(Presentation.statusSubtitle(snap) == nil, "setup guidance shows no disconnection message")
        #expect(snap.overall == .waitingDevice, "presentation does not change the engine state")
        snap.folders = [PresentationTests().folder(status: .waitingDevice)]
        #expect(Presentation.setupStep(snap) == nil)
        #expect(Presentation.statusTitle(snap) == "Dispositivo desconectado")
        snap.deviceEjected = true
        #expect(Presentation.statusTitle(snap) == "Dispositivo ejetado")
        snap.device = nil; snap.deviceEjected = false; snap.overall = .notConfigured
        #expect(Presentation.setupStep(snap) == .destination)
        #expect(Presentation.statusTitle(snap) == "Selecione o dispositivo externo")
        #expect(!Presentation.canSync(snap))
    }

    @Test("Orientação inicial nunca encobre falha, identidade incerta ou trabalho em andamento")
    func operationalWarnings() {
        var snap = StatusSnapshot.empty
        for state in [OverallStatus.attention, .critical] {
            snap.overall = state; snap.message = "Problema real do serviço"
            #expect(Presentation.setupStep(snap) == nil)
            #expect(Presentation.statusTitle(snap) == snap.title)
            #expect(Presentation.statusSubtitle(snap) == snap.message)
        }
        snap.overall = .waitingDevice
        snap.device = DeviceSnapshot(name: "Teste", isConnected: false, volume: nil, problem: .identityUncertain, rootPath: nil)
        #expect(Presentation.setupStep(snap) == nil)
        snap.device = nil; snap.overall = .initialCopy
        snap.progress = ProgressSnapshot(folderName: "Teste", phase: .copying, currentItem: "Arquivo", currentItemFraction: 0.5, itemsDone: 0, bytesDone: 0)
        #expect(Presentation.setupStep(snap) == nil)
        #expect(Presentation.statusTitle(snap) == OverallStatus.initialCopy.title)
    }
}
