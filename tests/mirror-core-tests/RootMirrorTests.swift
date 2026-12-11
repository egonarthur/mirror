import Foundation
import Testing
import os
@testable import MirrorCore

@Suite("Conteúdo diretamente na raiz — isolamento")
struct RootMirrorTests {
    func rootSandbox() throws -> Sandbox {
        let s = try Sandbox()
        s.folder.mirrorsVolumeRoot = true
        s.folder.destinationPath = ""
        return s
    }

    @Test("Raiz plana copia conteúdo sem pasta extra e preserva tudo que não pertence ao Mirror")
    func flatCopyAndDeletion() throws {
        let s = try rootSandbox()
        s.write("relatorio.txt", "original")
        s.write("Projeto/nota.txt", "nota")
        s.write("Pessoal/privado.txt", "pessoal", in: s.volume)
        s.write("avulso.txt", "avulso", in: s.volume)
        let source = Sandbox.fingerprint(s.source)
        let external = outsideFingerprint(s.volume, managed: ["relatorio.txt", "Projeto"])
        let first = s.sync()
        #expect(first.end == .completed && first.failures == 0)
        #expect(s.mirrorContent("relatorio.txt") == "original")
        #expect(s.mirrorContent("Projeto/nota.txt") == "nota")
        #expect(!FileManager.default.fileExists(atPath: s.root + "/docs"))
        #expect(outsideFingerprint(s.volume, managed: ["relatorio.txt", "Projeto"]) == external)
        s.write("relatorio.txt", "atualizado")
        let update = s.sync()
        #expect(update.failures == 0)
        #expect(s.mirrorContent("relatorio.txt") == "atualizado")
        try FileManager.default.removeItem(atPath: s.source + "/Projeto")
        #expect(s.sync().failures == 0)
        #expect(!FileManager.default.fileExists(atPath: s.volume + "/Projeto"))
        #expect(s.mirrorContent("Pessoal/privado.txt") == "pessoal")
        #expect(s.mirrorContent("avulso.txt") == "avulso")
        // The first copy never modified the originals; only the test's intentional edit changed them.
        #expect(source["Projeto/nota.txt"] != nil)
    }

    @Test("Colisões com arquivos e pastas existentes nunca são adotadas nem apagadas")
    func foreignCollisions() throws {
        let s = try rootSandbox()
        s.write("igual.txt", "origem")
        s.write("Pasta/origem.txt", "origem")
        s.write("igual.txt", "do usuário", in: s.volume)
        s.write("Pasta/privado.txt", "privado", in: s.volume)
        s.write("novo.txt", "permitido")
        let before = outsideFingerprint(s.volume, managed: ["novo.txt"])
        let result = s.sync()
        #expect(result.failures >= 2)
        #expect(outsideFingerprint(s.volume, managed: ["novo.txt"]) == before)
        #expect(s.mirrorContent("novo.txt") == "permitido")
        #expect(s.store.issues(folderID: s.folder.id).contains { $0.relativePath == "igual.txt" })
    }

    @Test("Item gerenciado substituído por terceiros é preservado; raiz inteira continua proibida sem registro")
    func replacedAndGuarded() throws {
        let s = try rootSandbox()
        s.write("arquivo.txt", "origem")
        #expect(s.sync().failures == 0)
        try FileManager.default.moveItem(atPath: s.volume + "/arquivo.txt", toPath: s.volume + "/anterior.txt")
        s.write("arquivo.txt", "arquivo alheio", in: s.volume)
        let before = outsideFingerprint(s.volume, managed: [])
        s.write("arquivo.txt", "origem nova")
        #expect(s.sync().failures > 0)
        #expect(outsideFingerprint(s.volume, managed: []) == before)
        #expect(throws: SyncFailure.self) { try DestinationGuard.verifyManagedArea(s.ctx.managing(s.volume)) }
    }

    @Test("Registro pendente recupera instalação interrompida; registro corrompido bloqueia sem tocar nos arquivos")
    func pendingAndCorruption() throws {
        let s = try rootSandbox()
        s.write("arquivo.txt", "dado")
        let ledger = try RootOwnership(s.ctx, folder: s.folder)
        ledger.prepareSource(try TreeScanner.list(s.source, side: .source))
        let tmp = s.ctx.temporaryDirectory + "/pendente.partial"
        try Data("dado".utf8).write(to: URL(fileURLWithPath: tmp))
        _ = try ledger.prepareInstall(tmp, to: s.volume + "/arquivo.txt")
        #expect(rename(tmp, s.volume + "/arquivo.txt") == 0)
        let recovered = try RootOwnership(s.ctx, folder: s.folder)
        #expect(recovered.owns("arquivo.txt"))
        let path = s.ctx.internalDirectory + "/root-\(s.folder.id.uuidString).json"
        try Data("inválido".utf8).write(to: URL(fileURLWithPath: path))
        let before = outsideFingerprint(s.volume, managed: [])
        s.write("arquivo.txt", "nova origem")
        #expect(s.sync().failures > 0)
        #expect(outsideFingerprint(s.volume, managed: []) == before)
    }

    @Test("Exclusões em massa só contam itens gerenciados e continuam exigindo confirmação")
    func massDeletion() throws {
        let s = try rootSandbox()
        for i in 0..<25 { s.write("item-\(i).txt", "\(i)") }
        s.write("pessoal.txt", "pessoal", in: s.volume)
        #expect(s.sync().failures == 0)
        for i in 0..<20 { try FileManager.default.removeItem(atPath: s.source + "/item-\(i).txt") }
        let held = s.sync()
        #expect(held.heldDeletion?.count == 20)
        #expect(s.mirrorContent("item-0.txt") == "0")
        #expect(s.sync(approved: 30).deleted == 20)
        #expect(s.mirrorContent("pessoal.txt") == "pessoal")
    }

    @Test("Conflito criado durante a transferência não é sobrescrito e caminhos com .. são bloqueados")
    func raceAndTraversal() throws {
        let s = try rootSandbox()
        s.write("arquivo.txt", "origem")
        FaultInjection.register(root: s.ctx.rootPath) { point, path in
            if point == .install { try? Data("terceiro".utf8).write(to: URL(fileURLWithPath: path)) }
            return nil
        }
        defer { FaultInjection.unregister(root: s.ctx.rootPath) }
        #expect(s.sync().failures > 0)
        #expect(s.mirrorContent("arquivo.txt") == "terceiro")
        let ledger = try RootOwnership(s.ctx, folder: s.folder)
        ledger.prepareSource(try TreeScanner.list(s.source, side: .source))
        #expect(throws: SyncFailure.self) { try ledger.verifyPath(s.volume + "/arquivo.txt/../alheio", allowMissing: true) }
    }
    @Test("Renomeações e escopos incrementais mantêm a propriedade dos itens")
    func renamesAndIncremental() throws {
        let s = try rootSandbox()
        s.write("arquivo.txt", "a"); s.write("Antiga/nota.txt", "n")
        #expect(s.sync().failures == 0)
        s.move("arquivo.txt", "Arquivo.txt"); s.move("Antiga", "Nova")
        #expect(s.sync().failures == 0)
        #expect(s.sync().changes == 0)
        s.write("Criada/arquivo.txt", "novo")
        #expect(s.sync([SyncScope(path: "Criada", recursive: true)]).failures == 0)
        #expect(s.mirrorContent("Criada/arquivo.txt") == "novo")
    }

    @Test("Substituição durante exclusão é bloqueada e links não são seguidos")
    func deletionRaceAndLinks() throws {
        let s = try rootSandbox()
        s.write("arquivo.txt", "nosso")
        #expect(s.sync().failures == 0)
        s.remove("arquivo.txt")
        let target = s.volume + "/arquivo.txt"
        FaultInjection.register(root: s.ctx.rootPath) { point, _ in
            if point == .remove {
                _ = rename(target, target + ".antigo")
                try? Data("alheio".utf8).write(to: URL(fileURLWithPath: target))
            }
            return nil
        }
        #expect(s.sync().failures > 0)
        FaultInjection.unregister(root: s.ctx.rootPath)
        #expect(s.mirrorContent("arquivo.txt") == "alheio")
        let outside = s.base + "/fora"
        try FileManager.default.createDirectory(atPath: outside, withIntermediateDirectories: true)
        try Data("fora".utf8).write(to: URL(fileURLWithPath: outside + "/intacto"))
        #expect(symlink(outside, s.volume + "/Pasta") == 0)
        s.write("Pasta/novo.txt", "novo")
        #expect(s.sync().failures > 0)
        #expect(!FileManager.default.fileExists(atPath: outside + "/novo.txt"))
        #expect(try String(contentsOfFile: outside + "/intacto", encoding: .utf8) == "fora")
    }

    @Test("Falha de confirmação mantém a cópia anterior e a integridade repara só itens gerenciados")
    func durabilityAndIntegrity() throws {
        let s = try rootSandbox()
        s.write("arquivo.txt", "primeira")
        #expect(s.sync().failures == 0)
        s.write("arquivo.txt", "segunda!")
        FaultInjection.register(root: s.ctx.rootPath) { point, _ in
            point == .durability ? SyncFailure(.ioError, side: .destination, errno: EIO, detail: "teste de confirmação") : nil
        }
        #expect(s.sync().failures > 0)
        FaultInjection.unregister(root: s.ctx.rootPath)
        #expect(s.mirrorContent("arquivo.txt") == "primeira")
        #expect(s.sync().failures == 0)
        try Data("adultero".utf8).write(to: URL(fileURLWithPath: s.volume + "/arquivo.txt"))
        var st = stat(); #expect(stat(s.source + "/arquivo.txt", &st) == 0)
        var times = [st.st_atimespec, st.st_mtimespec]
        #expect(utimensat(AT_FDCWD, s.volume + "/arquivo.txt", &times, 0) == 0)
        let result = IntegrityAuditor(folder: s.folder, ctx: s.ctx, store: s.store, progress: JobProgress(), cancel: CancellationToken()).run()
        #expect(result.repaired == 1)
        #expect(s.mirrorContent("arquivo.txt") == "segunda!")
    }

}

@Suite("Raiz plana com dispositivo simulado", .serialized,
       .enabled(if: ProcessInfo.processInfo.environment["MIRROR_DISK_TESTS"] != nil))
struct RootMirrorDiskTests {
    @Test("Fluxo dispositivo → origem → raiz: reinício, integridade, troca de destino e arquivos externos preservados", arguments: ["APFS", "ExFAT"])
    func lifecycle(fs: String) throws {
        let h = try ServiceHarness()
        let img = try DiskImage(fs: fs, name: "MFL\(Int.random(in: 1000...9999))", sizeMB: 300, in: h.base)
        let mount = img.mountPath!
        defer { h.service.stop() }
        h.put(mount + "/Pessoal/nunca.txt", "pessoal")
        h.put(mount + "/conflito.txt", "arquivo alheio")
        h.volumes.set([mount]); h.service.start(); h.choose(mount)
        h.write("copiado.txt", "primeira versão")
        h.write("Trabalho/nota.txt", "nota")
        let original = Sandbox.fingerprint(h.source)
        let rootChoice = DestinationChoice(base: "", contentsAtVolumeRoot: true)
        let plans = h.plan([h.source], rootChoice)
        #expect(plans.count == 1 && plans[0].contentsAtVolumeRoot && plans[0].problem == nil)
        #expect(h.add([FolderRequest(path: h.source, choice: rootChoice)]).count == 1)
        var snap = h.waitFor("flat root synced on \(fs)", timeout: 12) { $0.overall == .synced }
        guard snap.overall == .synced else { return }
        #expect(snap.folders[0].mirrorsVolumeRoot)
        #expect(snap.folders[0].destinationPath == mount)
        #expect(FileManager.default.fileExists(atPath: mount + "/copiado.txt"))
        #expect(FileManager.default.fileExists(atPath: mount + "/Trabalho/nota.txt"))
        #expect(Sandbox.fingerprint(h.source) == original)
        #expect(try String(contentsOfFile: mount + "/Pessoal/nunca.txt", encoding: .utf8) == "pessoal")
        try h.relaunch()
        h.waitFor("root ownership retained on \(fs)") { $0.overall == .synced }
        h.write("copiado.txt", "segunda versão")
        h.service.syncNow()
        h.waitFor("flat root updated on \(fs)") { $0.overall == .synced }
        #expect(try String(contentsOfFile: mount + "/copiado.txt", encoding: .utf8) == "segunda versão")
        if fs == "ExFAT" {
            let calls = OSAllocatedUnfairLock(initialState: 0)
            let raced = mount + "/concurrent.txt"
            FaultInjection.register(root: mount + "/Mirror") { point, path in
                guard point == .install, path == raced else { return nil }
                let count = calls.withLock { value in value += 1; return value }
                if count == 2 {
                    _ = rename(raced, mount + "/reservation-away.txt")
                    try? Data("arquivo criado por terceiro".utf8).write(to: URL(fileURLWithPath: raced))
                }
                return nil
            }
            h.write("concurrent.txt", "origem")
            h.service.syncNow()
            h.waitFor("reservation collision reported") { $0.issues.contains { $0.relativePath == "concurrent.txt" } }
            FaultInjection.unregister(root: mount + "/Mirror")
            #expect(try String(contentsOfFile: raced, encoding: .utf8) == "arquivo criado por terceiro")
            try FileManager.default.removeItem(atPath: h.source + "/concurrent.txt")
            h.service.syncNow()
            h.waitFor("foreign concurrent file preserved") { $0.overall == .synced }
        }
        h.service.runIntegrityAudit()
        h.service.drainControl()
        h.waitFor("integrity finished on \(fs)") { !$0.auditRunning }
        h.write("conflito.txt", "não pode substituir")
        h.service.syncNow()
        h.waitFor("collision reported on \(fs)") { $0.issues.contains { $0.relativePath == "conflito.txt" } }
        #expect(try String(contentsOfFile: mount + "/conflito.txt", encoding: .utf8) == "arquivo alheio")
        snap = h.service.currentSnapshot()
        let id = snap.folders[0].id
        // Direct root and other associations must not overlap.
        let other = h.makeSource("Outra origem")
        #expect(h.plan([other], DestinationChoice(base: "Mirror"))[0].problem != nil)
        let newFolder = DestinationChoice(base: "Cópia exclusiva", direct: true, createFolder: true)
        #expect(h.planChange(id, newFolder)?.plan.problem == nil)
        #expect(h.change(id, newFolder, reuse: false) == nil)
        h.waitFor("new exclusive folder on \(fs)") { $0.overall == .synced }
        #expect(try String(contentsOfFile: mount + "/copiado.txt", encoding: .utf8) == "segunda versão")
        #expect(FileManager.default.fileExists(atPath: mount + "/Cópia exclusiva/conflito.txt"))
        #expect(try String(contentsOfFile: mount + "/Pessoal/nunca.txt", encoding: .utf8) == "pessoal")
        h.service.stop()
    }
}
