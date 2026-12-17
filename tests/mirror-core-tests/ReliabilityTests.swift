import Foundation
import CryptoKit
import Testing
@testable import MirrorCore

/// Regression tests for the findings of the independent audit (docs/reports/AUDIT-2.md, removed in 1.3.5; see git history).
@Suite("Auditoria de homologação — regressões")
struct ReliabilityTests {
    private func sha(_ path: String) -> String { SHA256.hash(data: FileManager.default.contents(atPath: path) ?? Data()).description }

    @Test("A-01: falha na confirmação de gravação não instala a cópia nem registra conclusão")
    func durabilityFailure() throws {
        let s = try Sandbox()
        s.write("a.txt", "versão 1")
        s.sync()
        s.write("a.txt", "versão 2 mais longa")
        FaultInjection.register(root: s.ctx.rootPath) { point, _ in
            point == .durability ? SyncFailure(.ioError, side: .destination, errno: EIO, detail: "injected flush failure") : nil
        }
        defer { FaultInjection.unregister(root: s.ctx.rootPath) }
        let o = s.sync()
        #expect(o.updated == 0)
        #expect(s.mirrorContent("a.txt") == "versão 1", "previous copy preserved")
        #expect(s.store.issues(folderID: s.folder.id).first?.kind == .ioError)
        let updatedLogged = s.store.activities(ActivityFilter(kinds: [.updated], limit: 10)).contains { $0.relativePath == "a.txt" && $0.result == .completed }
        #expect(!updatedLogged, "never logged as completed")
        #expect(((try? FileManager.default.contentsOfDirectory(atPath: s.ctx.temporaryDirectory)) ?? []).isEmpty)
        FaultInjection.unregister(root: s.ctx.rootPath)
        s.sync()
        #expect(s.mirrorContent("a.txt") == "versão 2 mais longa")
    }

    @Test("A-02: dispositivo com outro marcador no mesmo caminho não recebe nenhuma operação")
    func identityMismatch() throws {
        let s = try Sandbox()
        s.write("a.txt", "x")
        let marker = VolumeMarker(token: UUID())
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        try enc.encode(marker).write(to: URL(fileURLWithPath: s.ctx.internalDirectory + "/volume.json"))
        // A device that inherited path and st_dev, with a different mirror on it.
        s.ctx.markerToken = UUID()
        let o = s.sync()
        guard case .aborted(let f) = o.end else { Issue.record("expected abort, got \(o.end)"); return }
        #expect(f.kind == .destinationLost)
        #expect(!s.mirrorHas(""), "nothing created on the other device")
        // The right device.
        s.ctx.markerToken = marker.token
        #expect(s.sync().end == .completed)
        #expect(s.mirrorContent("a.txt") == "x")
    }

    @Test("A-02: troca de dispositivo antes da fase de exclusões interrompe sem excluir")
    func identityCheckedBeforeDeletions() throws {
        let s = try Sandbox()
        let marker = VolumeMarker(token: UUID())
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        let markerPath = s.ctx.internalDirectory + "/volume.json"
        try enc.encode(marker).write(to: URL(fileURLWithPath: markerPath))
        s.ctx.markerToken = marker.token
        for i in 0..<5 { s.write("f\(i).txt", "\(i)") }
        s.sync()
        for i in 0..<5 { s.remove("f\(i).txt") }
        // The marker changes while the job runs (another device appeared under the same path).
        // The marker changes while the job runs (another device appeared under the same path),
        // after the start-of-job check and before the deletion phase.
        FaultInjection.register(root: s.ctx.rootPath) { point, _ in
            if point == .copyData { try? enc.encode(VolumeMarker(token: UUID())).write(to: URL(fileURLWithPath: markerPath)) }
            return nil
        }
        defer { FaultInjection.unregister(root: s.ctx.rootPath) }
        s.write("novo.txt", "n") // gives the job something to copy before deleting
        let o = s.sync()
        guard case .aborted = o.end else { Issue.record("expected abort, got \(o.end)"); return }
        #expect(s.mirrorNames().filter { $0.hasPrefix("f") }.count == 5, "no deletion on a device that is no longer the right one")
    }

    @Test("A-06: pendência dentro de subpasta que ficou ilegível não é dada como sincronizada")
    func issuesUnderUnreadableAreaKept() throws {
        let s = try Sandbox()
        s.write("d/ok.txt", "ok")
        s.write("d/salvando.txt", "x", age: 0) // busy
        s.sync()
        #expect(s.store.issues(folderID: s.folder.id).map(\.relativePath) == ["d/salvando.txt"])
        chmod(s.source + "/d", 0o000)
        defer { chmod(s.source + "/d", 0o755) }
        s.sync()
        let paths = Set(s.store.issues(folderID: s.folder.id).map(\.relativePath))
        #expect(paths.contains("d/salvando.txt"), "kept: nothing was verified there")
        let falseResolved = s.store.activities(ActivityFilter(kinds: [.issueResolved], limit: 10)).contains { $0.relativePath == "d/salvando.txt" }
        #expect(!falseResolved, "no 'synchronised' log for an item that was not read")
        #expect(s.mirrorContent("d/ok.txt") == "ok")
    }

    @Test("A-07 revisto (C-03): arquivo alterado continuamente nunca é instalado sem estabilidade; a cópia anterior fica")
    func perpetuallyBusyFile() throws {
        let s = try Sandbox()
        s.write("log.txt", "versão íntegra")
        s.sync()
        #expect(s.mirrorContent("log.txt") == "versão íntegra")
        s.write("log.txt", "versão em grav", age: 0) // same size, still being written
        for attempt in 1...10 {
            s.setAge("log.txt", 0)
            s.sync()
            #expect(s.mirrorContent("log.txt") == "versão íntegra", "attempt \(attempt): previous copy preserved")
        }
        let issue = s.store.issues(folderID: s.folder.id).first
        #expect(issue?.kind == .busy)
        // 1.0.3: checking the date is not a failed attempt; the next check is due as soon as the file settles.
        #expect(issue?.attempts == 1)
        #expect((issue?.nextRetry).map { $0.timeIntervalSince(issue!.lastAttempt) <= 3.1 } == true)
        // Once it stops changing, it is copied and the issue is resolved.
        s.setAge("log.txt", 60)
        s.sync()
        #expect(s.mirrorContent("log.txt") == "versão em grav")
        #expect(s.store.issues(folderID: s.folder.id).isEmpty)
    }

    @Test("A-08: arquivos grandes com mesmo tamanho e data mas conteúdo diferente não são confundidos")
    func bigMoveVerifiesContent() throws {
        let s = try Sandbox()
        let t = Date().addingTimeInterval(-3600)
        func big(_ rel: String, seed: UInt8) {
            s.writeBytes(rel, size: 9 << 20, seed: seed)
            var times = [timespec(tv_sec: Int(t.timeIntervalSince1970), tv_nsec: 0), timespec(tv_sec: Int(t.timeIntervalSince1970), tv_nsec: 0)]
            utimensat(AT_FDCWD, s.source + "/" + rel, &times, 0)
        }
        big("parte1.bin", seed: 1)
        s.sync()
        s.remove("parte1.bin")
        big("parte2.bin", seed: 2) // same size, same date, different bytes
        let o = s.sync()
        #expect(o.moved == 0)
        #expect(sha(s.mirror + "/parte2.bin") == sha(s.source + "/parte2.bin"))
        #expect(!s.mirrorHas("parte1.bin"))
        // A real move is still recognised.
        s.move("parte2.bin", "sub/parte2.bin")
        let o2 = s.sync()
        #expect(o2.moved == 1)
        #expect(sha(s.mirror + "/sub/parte2.bin") == sha(s.source + "/sub/parte2.bin"))
    }

    @Test("A-09: exclusão de árvore grande respeita cancelamento")
    func removalCancellable() throws {
        let s = try Sandbox()
        let dir = s.mirror + "/grande"
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        for i in 0..<200 { FileManager.default.createFile(atPath: dir + "/\(i)", contents: Data()) }
        let token = CancellationToken()
        token.cancel(.deviceRemoving)
        let ops = DestinationOps(ctx: s.ctx, progress: s.progress, cancel: token)
        #expect(throws: OperationCancelled.self) { try ops.remove(dir) }
        #expect(FileManager.default.fileExists(atPath: dir))
        try DestinationOps(ctx: s.ctx, progress: s.progress, cancel: CancellationToken()).remove(dir)
        #expect(!FileManager.default.fileExists(atPath: dir))
    }

    @Test("A-11: exFAT e FAT32 usam descarga completa antes do rename")
    func fullFlushOnNonJournaled() {
        #expect(DestinationOps.usesFullFlush(FileSystemCapabilities(type: "exfat", caseSensitive: false)))
        #expect(DestinationOps.usesFullFlush(FileSystemCapabilities(type: "msdos", caseSensitive: false)))
        #expect(!DestinationOps.usesFullFlush(FileSystemCapabilities(type: "apfs", caseSensitive: false)))
        #expect(!DestinationOps.usesFullFlush(FileSystemCapabilities(type: "hfs", caseSensitive: false)))
    }

    @Test("A-12: pasta de outro volume montada dentro da origem não é espelhada nem gera exclusões")
    func mountPointInsideSource() {
        let caps = FileSystemCapabilities(type: "apfs", caseSensitive: false)
        let src = DirListing(entries: [DirEntry(name: "Montado", kind: .directory, device: 9), DirEntry(name: "a.txt", kind: .file, device: 1)], device: 1)
        let dst = DirListing(entries: [DirEntry(name: "Montado", kind: .directory, device: 5)], device: 5)
        let plan = Planner.diff(source: src, destination: dst, context: PlanContext(caps: caps, exclusions: ExclusionMatcher([]), directory: ""))
        #expect(plan.deletions.isEmpty)
        #expect(plan.mkdirs.isEmpty)
        #expect(plan.existingDirs.isEmpty, "never descends into another volume")
        #expect(plan.copies.map(\.name) == ["a.txt"])
    }

    @Test("A-17: FAT32 tolera deslocamento de exatamente 1 h (horário de verão)")
    func fatDaylightSaving() {
        let t: Int64 = 1_700_000_000_000_000_000
        let a = DirEntry(name: "f", kind: .file, size: 10, mtimeNs: t)
        let shifted = DirEntry(name: "f", kind: .file, size: 10, mtimeNs: t + 3_600_000_000_000)
        let fat = FileSystemCapabilities(type: "msdos", caseSensitive: false)
        let apfs = FileSystemCapabilities(type: "apfs", caseSensitive: false)
        #expect(Planner.sameContent(a, shifted, caps: fat))
        #expect(!Planner.sameContent(a, shifted, caps: apfs))
        #expect(!Planner.sameContent(a, DirEntry(name: "f", kind: .file, size: 11, mtimeNs: t + 3_600_000_000_000), caps: fat))
        #expect(!Planner.sameContent(a, DirEntry(name: "f", kind: .file, size: 10, mtimeNs: t + 1_800_000_000_000), caps: fat))
    }

    @Test("A-18: ajuste de data não atravessa link para fora do espelho")
    func mtimeGuarded() throws {
        let s = try Sandbox()
        let outside = s.base + "/fora"
        try FileManager.default.createDirectory(atPath: outside, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: outside + "/alvo.txt", contents: Data("x".utf8))
        var before = stat(); lstat(outside + "/alvo.txt", &before)
        try FileManager.default.createDirectory(atPath: s.mirror, withIntermediateDirectories: true)
        symlink(outside, s.mirror + "/link")
        DestinationOps(ctx: s.ctx, progress: s.progress, cancel: CancellationToken()).setModificationTime(s.mirror + "/link/alvo.txt", mtimeNs: 1_000_000_000)
        var after = stat(); lstat(outside + "/alvo.txt", &after)
        #expect(after.st_mtimespec.tv_sec == before.st_mtimespec.tv_sec)
    }

    @Test("A-30: pastas cujo conteúdo direto é só uma subpasta homônima não são tomadas por renomeação")
    func dirRenameNeedsFiles() throws {
        let s = try Sandbox()
        s.write("ação/z/foto.jpg", "conteúdo A")
        s.sync()
        // Another, unrelated folder appears with the same shape, and the old one disappears.
        s.remove("ação")
        s.write("Projetos/z/foto.jpg", "conteúdo B diferente")
        let o = s.sync()
        #expect(o.renamed == 0)
        #expect(s.mirrorContent("Projetos/z/foto.jpg") == "conteúdo B diferente")
        // A genuine rename (folder with files) is still recognised.
        s.write("Fotos/a.txt", "a"); s.write("Fotos/b.txt", "b")
        s.sync()
        s.move("Fotos", "Fotos 2026")
        #expect(s.sync().renamed == 1)
        #expect(s.treesMatch().isEmpty)
    }

    @Test("A-19: item já ausente no dispositivo conta como excluído")
    func removeMissing() throws {
        let s = try Sandbox()
        try FileManager.default.createDirectory(atPath: s.mirror, withIntermediateDirectories: true)
        try DestinationOps(ctx: s.ctx, progress: s.progress, cancel: CancellationToken()).remove(s.mirror + "/nao-existe.txt")
    }

    @Test("Escopo dentro de área excluída é ignorado pelo motor (defesa própria, não só do serviço)")
    func scopeInsideExcluded() throws {
        let s = try Sandbox()
        s.folder.exclusions = ["cache/"]
        s.write("cache/sub/lixo.bin", "x")
        s.write("ok.txt", "ok")
        s.sync([SyncScope(path: "cache/sub", recursive: true), SyncScope(path: "", recursive: false)])
        #expect(!s.mirrorHas("cache"))
        #expect(s.mirrorHas("ok.txt"))
    }

    // MARK: Integrity audit

    @Test("A-05: cópia ilegível no dispositivo é divergência e é refeita; origem ilegível não conta como conferida")
    func auditHonesty() throws {
        let s = try Sandbox()
        s.write("a.txt", "a"); s.write("b.txt", "b"); s.write("c.txt", "c")
        s.sync()
        chmod(s.mirror + "/a.txt", 0o000)
        chmod(s.source + "/b.txt", 0o000)
        defer { chmod(s.source + "/b.txt", 0o644) }
        let r = IntegrityAuditor(folder: s.folder, ctx: s.ctx, store: s.store, progress: s.progress, cancel: CancellationToken()).run()
        #expect(r.finished)
        #expect(r.mismatches == ["a.txt"])
        #expect(r.repaired == 1)
        #expect(r.notVerified == 1, "b.txt could not be read: not counted as checked")
        #expect(r.filesChecked == 2)
        #expect(s.mirrorContent("a.txt") == "a")
        let msg = MirrorService.auditMessage(r)
        #expect(msg.contains("1 cópia(s) divergente(s) substituída(s)"))
        #expect(msg.contains("1 item(ns) não puderam ser verificados"))
        #expect(!msg.contains("nenhuma divergência"))
    }

    @Test("A-05: divergência que não pôde ser corrigida é informada como pendente")
    func auditPendingMessage() {
        var r = IntegrityAuditor.Result()
        r.filesChecked = 10
        r.mismatches = ["x", "y"]
        r.repaired = 1
        let msg = MirrorService.auditMessage(r)
        #expect(msg.contains("1 divergência(s) ainda pendente(s)"))
        #expect(msg.contains("1 cópia(s) divergente(s) substituída(s)"))
    }

    @Test("A-04: falha do dispositivo durante a verificação encerra a rodada (não é cancelamento)")
    func auditDeviceFailure() throws {
        let s = try Sandbox()
        s.write("a.txt", "a")
        s.sync()
        s.ctx.markerToken = UUID() // marker missing / different: not the validated device
        let r = IntegrityAuditor(folder: s.folder, ctx: s.ctx, store: s.store, progress: s.progress, cancel: CancellationToken()).run()
        #expect(r.deviceFailure?.kind == .destinationLost)
        #expect(r.cancelled == nil)
        #expect(!r.finished)
    }

    @Test("A-10: verificação interrompida retoma de onde parou (pelo caminho do último arquivo)")
    func auditResume() throws {
        let s = try Sandbox()
        for i in 0..<10 { s.write("f\(i).txt", "\(i)") }
        s.sync()
        let full = IntegrityAuditor(folder: s.folder, ctx: s.ctx, store: s.store, progress: s.progress, cancel: CancellationToken()).run()
        #expect(full.filesChecked == 10)
        #expect(full.lastCompleted == "f9.txt")
        let resumed = IntegrityAuditor(folder: s.folder, ctx: s.ctx, store: s.store, progress: s.progress, cancel: CancellationToken(), resumeAfter: "f6.txt").run()
        #expect(resumed.filesChecked == 3)
        #expect(resumed.lastCompleted == "f9.txt")
    }

    // MARK: Persistence

    @Test("A-13: banco de dados danificado é preservado à parte e o serviço inicia")
    func corruptedDatabase() throws {
        let dir = URL(fileURLWithPath: DestinationGuard.realPath(NSTemporaryDirectory())! + "/mirror-db-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try Data(repeating: 0x5A, count: 64 * 1024).write(to: dir.appendingPathComponent("mirror.sqlite"))
        let (store, warning) = try MirrorService.openStore(in: dir)
        #expect(warning != nil)
        #expect(store.isHealthy())
        let aside = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.hasPrefix("mirror.unreadable-") }
        #expect(!aside.isEmpty, "damaged file kept for diagnosis")
        // A healthy database is opened as is.
        let (_, w2) = try MirrorService.openStore(in: dir)
        #expect(w2 == nil)
    }
}
