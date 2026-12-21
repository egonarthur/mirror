import Foundation
import Testing
@testable import MirrorCore

@Suite("Motor de sincronização — funcional")
struct SyncEngineFunctionalTests {
    @Test("Primeira clonagem copia tudo e preserva a estrutura")
    func initialClone() throws {
        let s = try Sandbox()
        s.write("a.txt", "alpha")
        s.write("vazio.txt", "")
        s.write(".oculto", "h")
        s.write("com espaço/arquivo com espaço.txt", "s")
        s.write("ação/coração ünïcødé 日本.txt", "u")
        s.write("deep/1/2/3/4/5/6/7/8/9/10/fundo.txt", "deep")
        s.mkdir("pasta vazia")
        symlink("a.txt", s.source + "/link-relativo")
        symlink("/etc/hosts", s.source + "/link-absoluto")
        chmod(s.source + "/a.txt", 0o640)
        let before = Sandbox.fingerprint(s.source)

        let o = s.sync()
        #expect(o.end == .completed)
        #expect(s.treesMatch().isEmpty, "\(s.treesMatch())")
        #expect(o.fullScan?.files == 8)
        // Links are copied as links, never followed.
        #expect((try? FileManager.default.destinationOfSymbolicLink(atPath: s.mirror + "/link-absoluto")) == "/etc/hosts")
        var st = stat()
        lstat(s.mirror + "/a.txt", &st)
        #expect(st.st_mode & 0o777 == 0o640)
        // Source untouched (content, dates, permissions, flags).
        #expect(Sandbox.fingerprint(s.source) == before)
        // No temporary leftovers.
        #expect((try FileManager.default.contentsOfDirectory(atPath: s.ctx.temporaryDirectory)).isEmpty)
    }

    @Test("Sincronização incremental não recopia arquivos inalterados")
    func incremental() throws {
        let s = try Sandbox()
        for i in 0..<50 { s.write("f\(i).txt", "conteúdo \(i)") }
        #expect(s.sync().copied == 50)
        let o = s.sync()
        #expect(o.changes == 0 && o.dirsCreated == 0 && o.metadataFixed == 0)
    }

    @Test("Modificação atualiza o destino e preserva a data")
    func modification() throws {
        let s = try Sandbox()
        s.write("doc.txt", "v1", age: 120)
        s.sync()
        s.write("doc.txt", "versão 2", age: 30)
        let o = s.sync()
        #expect(o.updated == 1)
        #expect(s.mirrorContent("doc.txt") == "versão 2")
        #expect(s.treesMatch().isEmpty)
    }

    @Test("Exclusões de arquivos e pastas são replicadas")
    func deletions() throws {
        let s = try Sandbox()
        for i in 0..<5 { s.write("keep\(i).txt") }
        s.write("apagar.txt")
        s.write("pasta/a.txt"); s.write("pasta/sub/b.txt")
        s.sync()
        s.remove("apagar.txt")
        s.remove("pasta")
        let o = s.sync()
        #expect(o.deleted == 3)
        #expect(!s.mirrorHas("apagar.txt") && !s.mirrorHas("pasta"))
        #expect(s.treesMatch().isEmpty)
    }

    @Test("Renomear pasta vira rename no destino, sem recópia")
    func renameDirectory() throws {
        let s = try Sandbox()
        for i in 0..<10 { s.write("Projeto/arquivo\(i).txt", "conteúdo \(i)") }
        s.write("Projeto/sub/x.txt")
        s.sync()
        s.move("Projeto", "Projeto Final")
        let o = s.sync()
        #expect(o.renamed == 1)
        #expect(o.copied == 0)
        #expect(o.deleted == 0)
        #expect(s.treesMatch().isEmpty)
    }

    @Test("Arquivo grande movido entre pastas vira rename, sem recópia")
    func moveLargeFile() throws {
        let s = try Sandbox()
        s.writeBytes("Entrada/video.mov", size: 9 << 20)
        s.write("Arquivo/nota.txt")
        s.sync()
        s.move("Entrada/video.mov", "Arquivo/2026/video.mov")
        let o = s.sync()
        #expect(o.moved == 1)
        #expect(o.copied == 0)
        #expect(o.bytes == 0)
        #expect(s.treesMatch().isEmpty)
    }

    @Test("Duas origens de mesmo tamanho e data não disputam um único arquivo movido")
    func ambiguousLargeMove() throws {
        let s = try Sandbox()
        s.writeBytes("a", size: 8 << 20)
        s.sync()
        s.move("a", "b")
        try FileManager.default.copyItem(atPath: s.source + "/b", toPath: s.source + "/c")
        let result = s.sync()
        #expect(result.moved == 0)
        #expect(result.copied == 2)
        #expect(result.deleted == 1)
        #expect(s.treesMatch().isEmpty)
    }

    @Test("Renomeação só de maiúsculas/minúsculas em destino que não as diferencia")
    func caseOnlyRename() throws {
        let s = try Sandbox()
        guard !s.ctx.caps.caseSensitive else { return } // only meaningful on case-insensitive volumes
        s.write("relatorio.txt", "r")
        s.sync()
        s.move("relatorio.txt", "RELATORIO.txt")
        let o = s.sync()
        #expect(o.renamed == 1)
        #expect(s.mirrorNames() == ["RELATORIO.txt"])
        #expect(s.mirrorContent("RELATORIO.txt") == "r")
    }

    @Test("Mudança de tipo: arquivo vira pasta e pasta vira arquivo")
    func typeChanges() throws {
        let s = try Sandbox()
        s.write("item", "arquivo")
        s.write("outro/dentro.txt")
        s.sync()
        s.remove("item"); s.write("item/agora-pasta.txt")
        s.remove("outro"); s.write("outro", "agora arquivo")
        let o = s.sync()
        #expect(o.end == .completed)
        #expect(s.treesMatch().isEmpty, "\(s.treesMatch())")
    }

    @Test("Destino alterado manualmente é reconciliado com a origem")
    func destinationDrift() throws {
        let s = try Sandbox()
        s.write("a.txt", "original"); s.write("b.txt", "b"); s.write("c/d.txt", "d")
        s.sync()
        try "adulterado!".write(toFile: s.mirror + "/a.txt", atomically: false, encoding: .utf8)
        unlink(s.mirror + "/b.txt")
        try "lixo".write(toFile: s.mirror + "/extra.txt", atomically: false, encoding: .utf8)
        try FileManager.default.removeItem(atPath: s.mirror + "/c")
        let o = s.sync()
        #expect(o.end == .completed)
        #expect(s.treesMatch().isEmpty, "\(s.treesMatch())")
    }

    @Test("Pastas com o mesmo nome em caminhos diferentes não colidem")
    func sameNameFolders() throws {
        let a = try Sandbox(name: "Fotos")
        a.write("1.jpg", "a")
        let b = try Sandbox(name: "Fotos")
        b.write("2.jpg", "b")
        // Same device directory for both mappings, with distinct destination names.
        b.ctx = a.ctx
        b.folder.destinationName = SourceValidator.uniqueDestinationName(for: b.folder.sourcePath, taken: [a.folder.destinationName])
        #expect(b.folder.destinationName == "Fotos (2)")
        a.sync(); b.sync()
        #expect(a.mirrorNames() == ["1.jpg"])
        #expect(b.mirrorNames() == ["2.jpg"])
    }

    @Test("Exclusões configuradas: não copia e não apaga no destino")
    func exclusions() throws {
        let s = try Sandbox()
        s.write("src/app.js"); s.write("node_modules/lib/index.js"); s.write("tmp.tmp"); s.write("deep/x/node_modules/y.js")
        s.folder.exclusions = ["node_modules/", "*.tmp"]
        s.sync()
        #expect(s.mirrorNames() == ["deep", "src"])
        #expect(!s.mirrorHas("deep/x/node_modules"))
        // A copy that already exists on the device is left alone.
        try FileManager.default.createDirectory(atPath: s.mirror + "/node_modules", withIntermediateDirectories: true)
        let o = s.sync()
        #expect(o.deleted == 0)
        #expect(s.mirrorHas("node_modules"))
    }

    @Test("Arquivos vazios, grandes e muitos arquivos")
    func sizes() throws {
        let s = try Sandbox()
        s.write("vazio", "")
        s.writeBytes("grande.bin", size: 70 << 20)
        for i in 0..<300 { s.write("muitos/\(i % 10)/f\(i).txt", "\(i)") }
        let o = s.sync()
        #expect(o.copied == 302)
        #expect(s.treesMatch().isEmpty)
    }
}

@Suite("Motor de sincronização — segurança e falhas")
struct SyncEngineSafetyTests {
    @Test("Subpasta ilegível na origem NUNCA apaga as cópias (falha do openrsync)")
    func unreadableSubdirectoryNeverDeletes() throws {
        let s = try Sandbox()
        s.write("ok/a.txt"); s.write("bloqueada/b.txt"); s.write("bloqueada/c.txt")
        s.sync()
        chmod(s.source + "/bloqueada", 0o000)
        defer { chmod(s.source + "/bloqueada", 0o755) }
        let o = s.sync()
        #expect(o.deleted == 0)
        #expect(o.fullScan == nil)
        #expect(o.fullScanAllocated == nil)
        #expect(s.mirrorHas("bloqueada/b.txt") && s.mirrorHas("bloqueada/c.txt"))
        let issues = s.store.issues(folderID: s.folder.id)
        #expect(issues.contains { $0.relativePath == "bloqueada" && $0.kind == .sourcePermission })
        // Permission restored: issue resolved, nothing lost.
        chmod(s.source + "/bloqueada", 0o755)
        let o2 = s.sync()
        #expect(o2.resolvedIssues >= 1)
        #expect(o2.fullScan?.files == 3)
        #expect(s.store.issues(folderID: s.folder.id).isEmpty)
        #expect(s.treesMatch().isEmpty)
    }

    @Test("Falha ao criar subpasta invalida a contagem e o tempo inclui a operação")
    func failedDirectoryScan() throws {
        let s = try Sandbox()
        s.write("nova/arquivo")
        FaultInjection.register(root: s.ctx.rootPath) { point, _ in
            guard point == .makeDirectory else { return nil }
            Thread.sleep(forTimeInterval: 0.015)
            return SyncFailure(.transient, side: .destination, detail: "test")
        }
        defer { FaultInjection.unregister(root: s.ctx.rootPath) }
        let result = s.sync()
        #expect(result.failures == 1)
        #expect(result.fullScan == nil)
        #expect(result.durationMs >= 10)
    }

    @Test("Arquivo ilegível isola a falha e os demais seguem")
    func unreadableFileIsolated() throws {
        let s = try Sandbox()
        for i in 0..<5 { s.write("f\(i).txt") }
        s.write("secreto.txt")
        chmod(s.source + "/secreto.txt", 0o000)
        defer { chmod(s.source + "/secreto.txt", 0o644) }
        let o = s.sync()
        #expect(o.end == .completed)
        #expect(o.copied == 5)
        #expect(o.failures == 1)
        #expect(s.store.issues(folderID: s.folder.id).map(\.relativePath) == ["secreto.txt"])
    }

    @Test("Origem ausente não é interpretada como exclusão em massa")
    func missingSourceRoot() throws {
        let s = try Sandbox()
        for i in 0..<20 { s.write("f\(i).txt") }
        s.sync()
        let moved = s.base + "/src/elsewhere"
        Foundation.rename(s.source, moved)
        let o = s.sync()
        guard case .sourceUnavailable = o.end else { Issue.record("expected sourceUnavailable, got \(o.end)"); return }
        #expect(s.mirrorNames().count == 20)
        // A different folder recreated at the same path is not trusted automatically.
        try FileManager.default.createDirectory(atPath: s.source, withIntermediateDirectories: true)
        let o2 = s.sync()
        guard case .sourceUnavailable(let f) = o2.end else { Issue.record("expected replaced source to be refused"); return }
        #expect(f.detail.contains("replaced"))
        #expect(s.mirrorNames().count == 20)
    }

    @Test("Barreira de exclusão em massa retém e libera mediante confirmação")
    func massDeletion() throws {
        let s = try Sandbox()
        for i in 0..<40 { s.write("f\(i).txt") }
        s.sync()
        for i in 0..<30 { s.remove("f\(i).txt") }
        s.write("novo.txt")
        let o = s.sync()
        #expect(o.heldDeletion?.count == 30)
        #expect(o.deleted == 0)
        #expect(o.copied == 1, "other operations continue while deletions are held")
        #expect(s.mirrorNames().count == 41)
        let o2 = s.sync(approved: 30)
        #expect(o2.heldDeletion == nil)
        #expect(o2.deleted == 30)
        #expect(s.treesMatch().isEmpty)
    }

    @Test("Exclusões cotidianas não pedem confirmação")
    func normalDeletionsPass() throws {
        let s = try Sandbox()
        for i in 0..<40 { s.write("f\(i).txt") }
        s.sync()
        for i in 0..<5 { s.remove("f\(i).txt") }
        let o = s.sync()
        #expect(o.heldDeletion == nil && o.deleted == 5)
    }

    @Test("Link simbólico no destino não permite escrever nem apagar fora do espelho")
    func symlinkEscapeBlocked() throws {
        let s = try Sandbox()
        s.write("pasta/a.txt", "a")
        s.sync()
        // Attacker/user replaces a mirrored folder with a link to an outside directory.
        let outside = s.base + "/fora"
        try FileManager.default.createDirectory(atPath: outside, withIntermediateDirectories: true)
        try "intocável".write(toFile: outside + "/importante.txt", atomically: false, encoding: .utf8)
        try FileManager.default.removeItem(atPath: s.mirror + "/pasta")
        symlink(outside, s.mirror + "/pasta")
        s.write("pasta/b.txt", "b")
        let o = s.sync()
        #expect(o.end == .completed)
        // Outside directory untouched; the link was replaced by a real folder.
        #expect((try FileManager.default.contentsOfDirectory(atPath: outside)) == ["importante.txt"])
        #expect(s.treesMatch().isEmpty, "\(s.treesMatch())")
    }

    @Test("Guarda bloqueia caminhos fora da raiz e em outro dispositivo")
    func guardRejectsOutside() throws {
        let s = try Sandbox()
        #expect(throws: SyncFailure.self) { try DestinationGuard.verifyDirectory(s.base, s.ctx) }
        var other = s.ctx
        other.deviceID = s.ctx.deviceID &+ 1
        #expect(throws: SyncFailure.self) { try DestinationGuard.verifyDirectory(s.root, other) }
        let ops = DestinationOps(ctx: s.ctx, progress: JobProgress(), cancel: CancellationToken())
        #expect(throws: SyncFailure.self) { try ops.remove(s.source) }
        #expect(FileManager.default.fileExists(atPath: s.source))
    }

    @Test("Arquivo ainda sendo salvo aguarda e depois é copiado")
    func busyFile() throws {
        let s = try Sandbox()
        s.write("salvando.docx", "parcial", age: 0)
        s.write("pronto.txt")
        let o = s.sync()
        #expect(o.copied == 1)
        let issue = s.store.issues(folderID: s.folder.id).first
        #expect(issue?.kind == .busy)
        #expect(issue?.nextRetry != nil)
        s.setAge("salvando.docx", 10)
        let o2 = s.sync([SyncScope(path: "", recursive: false)])
        #expect(o2.copied == 1)
        #expect(o2.resolvedIssues == 1)
        #expect(s.store.issues(folderID: s.folder.id).isEmpty)
    }

    @Test("Interrupção no meio não deixa arquivo parcial e a repetição conclui (idempotência)")
    func interruptedAndResumed() throws {
        let s = try Sandbox()
        s.writeBytes("a.bin", size: 80 << 20)
        s.sync()
        s.writeBytes("a.bin", size: 80 << 20, seed: 7, age: 30)
        let before = s.mirror + "/a.bin"
        let oldData = FileManager.default.contents(atPath: before)
        let token = CancellationToken()
        // Cancel as soon as the copy reports progress.
        let progress = s.progress
        let watcher = Thread {
            while progress.snapshot.currentItemCopied == 0 { usleep(200) }
            token.cancel(.deviceRemoving)
        }
        watcher.start()
        let o = s.sync(cancel: token)
        #expect(o.end == .cancelled(.deviceRemoving))
        #expect(FileManager.default.contents(atPath: before) == oldData, "previous copy must be intact")
        #expect((try FileManager.default.contentsOfDirectory(atPath: s.ctx.temporaryDirectory)).isEmpty)
        let o2 = s.sync()
        #expect(o2.updated == 1)
        #expect(s.treesMatch().isEmpty)
        #expect(s.sync().changes == 0)
    }

    @Test("Temporários órfãos são removidos somente na pasta interna")
    func orphanTemporaries() throws {
        let s = try Sandbox()
        FileManager.default.createFile(atPath: s.ctx.temporaryDirectory + "/X.partial", contents: Data([1]))
        FileManager.default.createFile(atPath: s.root + "/usuario.partial", contents: Data([1]))
        #expect(DestinationOps.cleanTemporaryFiles(s.ctx) == 1)
        #expect(FileManager.default.fileExists(atPath: s.root + "/usuario.partial"))
    }

    @Test("Arquivo bloqueado (uchg) no destino é substituído e apagado sem erro")
    func lockedDestinationFile() throws {
        let s = try Sandbox()
        s.write("a.txt", "1"); s.write("b.txt", "2")
        s.sync()
        chflags(s.mirror + "/a.txt", UInt32(UF_IMMUTABLE))
        chflags(s.mirror + "/b.txt", UInt32(UF_IMMUTABLE))
        s.write("a.txt", "novo", age: 30)
        s.remove("b.txt")
        let o = s.sync()
        #expect(o.updated == 1 && o.deleted == 1)
        #expect(s.treesMatch().isEmpty)
    }

    @Test("Escopos por evento: duplicados e fora de ordem não causam inconsistência")
    func duplicateAndOutOfOrderScopes() throws {
        let s = try Sandbox()
        s.write("a/1.txt"); s.write("a/b/2.txt")
        s.sync()
        s.write("a/b/3.txt"); s.remove("a/1.txt")
        let scopes = [SyncScope(path: "a/b", recursive: false), SyncScope(path: "a", recursive: false),
                      SyncScope(path: "a/b", recursive: false), SyncScope(path: "a/b", recursive: false)]
        let o = s.sync(scopes.reversed())
        #expect(o.copied == 1 && o.deleted == 1)
        #expect(s.treesMatch().isEmpty)
        // An event for a directory that no longer exists is harmless.
        s.remove("a/b")
        s.sync([SyncScope(path: "a/b", recursive: false)])
        #expect(s.treesMatch().isEmpty)
    }

    @Test("Diretório inexistente no destino num escopo profundo é criado com seus ancestrais")
    func deepScopeCreatesAncestors() throws {
        let s = try Sandbox()
        s.sync()
        s.write("x/y/z/novo.txt")
        let o = s.sync([SyncScope(path: "x/y/z", recursive: false)])
        #expect(o.copied == 1)
        #expect(s.mirrorHas("x/y/z/novo.txt"))
    }
}

@Suite("Motor de sincronização — casos de borda")
struct SyncEngineEdgeTests {
    @Test("Item estranho ocupando o nome da pasta no dispositivo: problema da pasta, não do dispositivo")
    func folderRootBlocked() throws {
        let s = try Sandbox()
        s.write("a.txt")
        FileManager.default.createFile(atPath: s.mirror, contents: Data("não é pasta".utf8))
        let o = s.sync()
        #expect(o.end == .completed)
        #expect(o.copied == 0)
        #expect(s.store.issues(folderID: s.folder.id).first?.kind == .incompatible)
        #expect(FileManager.default.contents(atPath: s.mirror) == Data("não é pasta".utf8), "never touched")
    }

    @Test("Consultas de pendências limitadas e próximas tentativas")
    func issueQueries() throws {
        let s = try Sandbox()
        let id = UUID()
        for i in 0..<30 { _ = s.store.upsertIssue(folderID: id, relativePath: "f\(i)", failure: SyncFailure(.busy, side: .source, detail: "")) }
        _ = s.store.upsertIssue(folderID: id, relativePath: "perm", failure: SyncFailure(.incompatible, side: .destination, detail: ""))
        #expect(s.store.issueCounts()[id] == 31)
        #expect(s.store.issues(limit: 5).count == 5)
        #expect(s.store.dueIssues(now: Date().addingTimeInterval(10), limit: 100).count == 30, "permanent issues are never 'due'")
        #expect(s.store.dueIssues(now: Date(), limit: 100).isEmpty)
        let next = s.store.nextRetry(after: Date(), folders: [id])
        #expect(next != nil && next! > Date())
        #expect(s.store.nextRetry(after: Date(), folders: [UUID()]) == nil)
        let active = UUID()
        let later = Date().addingTimeInterval(60)
        _ = s.store.upsertIssue(folderID: active, relativePath: "ativo", failure: SyncFailure(.busy, side: .source, detail: ""), now: later)
        let now = later.addingTimeInterval(10)
        #expect(s.store.dueIssues(now: now, limit: 1, folders: [active]).map(\.folderID) == [active])
        #expect(s.store.dueIssues(now: now, limit: 1, folders: []).isEmpty)
    }
}

@Suite("Agendamento — garantia de progresso")
struct SchedulingTests {
    @Test("Pendência dentro de pasta que deixou de existir é resolvida pelo escopo de nova tentativa")
    func issueUnderVanishedDirectory() throws {
        let s = try Sandbox()
        s.write("a/dir/x.txt")
        s.sync()
        _ = s.store.upsertIssue(folderID: s.folder.id, relativePath: "a/dir/x.txt", failure: SyncFailure(.transient, side: .destination, detail: ""))
        s.remove("a/dir")
        // Same scope the service builds for this issue: the source path is gone, so it is the parent, non-recursive.
        let o = s.sync([SyncScope(path: "a/dir", recursive: false)])
        #expect(o.end == .completed)
        #expect(s.store.issues(folderID: s.folder.id).isEmpty)
        #expect(!s.mirrorHas("a/dir"))
    }

    @Test("Pendência adiada avança tentativa e próxima data")
    func postpone() throws {
        let s = try Sandbox()
        let (_, issue) = s.store.upsertIssue(folderID: s.folder.id, relativePath: "x", failure: SyncFailure(.transient, side: .destination, detail: ""))
        s.store.postponeIssue(issue)
        let after = s.store.issues(folderID: s.folder.id)[0]
        #expect(after.attempts == 2)
        #expect(after.nextRetry! > Date().addingTimeInterval(20))
    }
}
