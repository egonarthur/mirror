import Foundation
import Testing
@testable import MirrorCore

@Suite("Origem antes do destino")
struct SourceFirstSetupTests {
    @Test("Aviso de gravação permanece até os ajustes serem salvos")
    func saveWarning() throws {
        let h = try ServiceHarness()
        h.service.start()
        h.service.drainControl()
        let file = h.env.supportDirectory.appendingPathComponent("config.json")
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        h.service.setMassDeletionPolicy(.default)
        #expect(h.service.currentSnapshot().startupWarning?.contains("salvar") == true)
        try FileManager.default.removeItem(at: file)
        h.service.setMassDeletionPolicy(.default)
        #expect(h.service.currentSnapshot().startupWarning == nil)
    }

    @Test("Adicionar origem sem dispositivo só salva a configuração; reinício preserva a escolha")
    func addSourceWithoutDestination() throws {
        let h = try ServiceHarness()
        h.write("documento.txt", "original intacto")
        let before = Sandbox.fingerprint(h.source)
        h.service.start()
        #expect(h.add(h.source) == [.added(name: "Trabalho")])
        let snap = h.waitFor("source configured, no device") { $0.folders.count == 1 && $0.device == nil }
        #expect(snap.overall == .notConfigured)
        #expect(snap.progress == nil && snap.lastSuccessfulSync == nil)
        #expect(snap.folders[0].destinationPath == nil)
        try h.relaunch()
        h.waitFor("source retained after relaunch") { $0.folders.count == 1 && $0.device == nil }
        #expect(Sandbox.fingerprint(h.source) == before)
    }
}

@Suite("Origem primeiro, autorização depois", .serialized,
       .enabled(if: ProcessInfo.processInfo.environment["MIRROR_DISK_TESTS"] != nil))
struct SourceFirstAuthorizationDiskTests {
    @Test("Escolher dispositivo depois da origem nunca copia antes de autorizar o destino", .timeLimit(.minutes(3)))
    func authorizationAfterSource() throws {
        let h = try ServiceHarness()
        h.write("documento.txt", "original intacto")
        let beforeSource = Sandbox.fingerprint(h.source)
        h.service.start()
        #expect(h.add(h.source) == [.added(name: "Trabalho")])
        let img = try DiskImage(fs: "APFS", name: "MirrorSourceFirst-\(Int.random(in: 1000...9999))", in: h.base)
        let mount = img.mountPath!
        h.put(mount + "/Pessoal/preservar.txt", "arquivo fora do espelho")
        h.volumes.set([mount])
        h.choose(mount)
        let snap = h.waitFor("awaiting authorization after choosing device") {
            $0.device?.isConnected == true && $0.folders.first?.status == .awaitingAuthorization
        }
        let id = try #require(snap.folders.first?.id)
        #expect(snap.progress == nil)
        #expect(!FileManager.default.fileExists(atPath: mount + "/Mirror/Trabalho"))
        #expect(h.change(id, DestinationChoice(base: "Mirror")) == nil)
        h.waitFor("authorized and synced") { $0.overall == .synced }
        #expect(FileManager.default.contentsEqual(atPath: mount + "/Mirror/Trabalho/documento.txt", andPath: h.source + "/documento.txt"))
        #expect(try String(contentsOfFile: mount + "/Pessoal/preservar.txt", encoding: .utf8) == "arquivo fora do espelho")
        #expect(Sandbox.fingerprint(h.source) == beforeSource)
    }
}
