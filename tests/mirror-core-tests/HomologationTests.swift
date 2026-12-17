import Foundation
import os
import Testing
@testable import MirrorCore

/// Regression tests for the findings of the 1.0.2 homologation (docs/reports/AUDIT-3.md, removed in 1.3.5; see git history).
@Suite("Homologação 1.0.2 — regressões")
struct HomologationTests {
    private func mtimeNs(_ path: String) -> Int64 {
        var st = stat()
        lstat(path, &st)
        return TreeScanner.timespecNs(st.st_mtimespec)
    }

    /// Rewrites a file keeping its size and putting its dates back (what some tools do).
    private func rewriteKeepingDate(_ path: String, _ content: String) {
        var st = stat()
        lstat(path, &st)
        try! content.write(toFile: path, atomically: false, encoding: .utf8)
        var times = [st.st_atimespec, st.st_mtimespec]
        utimensat(AT_FDCWD, path, &times, 0)
    }

    // MARK: C-01 device gate

    @Test("C-01: portão de dispositivo — espera limitada, falha imediata enquanto preso, uma única chamada presa, recuperação")
    func deviceGate() {
        let gate = DeviceGate(label: "test.gate", timeout: 0.3)
        #expect(gate.run { 42 } == 42)
        let release = DispatchSemaphore(value: 0)
        let entered = OSAllocatedUnfairLock(initialState: 0)
        let recovered = DispatchSemaphore(value: 0)
        gate.onRecovered = { recovered.signal() }
        let t0 = Date()
        let r: Int? = gate.run { entered.withLock { $0 += 1 }; release.wait(); return 1 }
        #expect(r == nil, "the caller stops waiting")
        #expect(Date().timeIntervalSince(t0) < 2)
        #expect(gate.isStuck)
        for _ in 0..<50 {
            let t = Date()
            #expect(gate.run { entered.withLock { $0 += 1 }; return 2 } == nil)
            #expect(Date().timeIntervalSince(t) < 0.1, "fails at once while stuck")
        }
        #expect(entered.withLock { $0 } == 1, "nothing else was started behind the stuck call")
        release.signal()
        #expect(recovered.wait(timeout: .now() + 5) == .success)
        #expect(!gate.isStuck)
        #expect(gate.run { 3 } == 3)
    }

    // MARK: C-03 files that keep changing

    @Test("C-03: reescrita durante a cópia com a data restaurada é detectada (ctime); a cópia anterior fica")
    func rewriteDuringCopyWithRestoredDate() throws {
        let s = try Sandbox()
        s.write("doc.txt", "AAAA versão 1")
        s.sync()
        s.write("doc.txt", "BBBB versão 2")
        let path = s.source + "/doc.txt"
        let fired = OSAllocatedUnfairLock(initialState: false)
        FaultInjection.register(root: s.ctx.rootPath) { point, _ in
            guard point == .durability, !fired.withLock({ v in defer { v = true }; return v }) else { return nil }
            // Another program rewrites the file while it is being copied and puts the old date back.
            var st = stat()
            lstat(path, &st)
            try? "CCCC versão 3".write(toFile: path, atomically: false, encoding: .utf8)
            var times = [st.st_atimespec, st.st_mtimespec]
            utimensat(AT_FDCWD, path, &times, 0)
            return nil
        }
        defer { FaultInjection.unregister(root: s.ctx.rootPath) }
        let o = s.sync()
        #expect(o.updated == 0, "an inconsistent image is never installed")
        #expect(s.mirrorContent("doc.txt") == "AAAA versão 1", "previous complete copy preserved")
        #expect(s.store.issues(folderID: s.folder.id).first?.kind == .busy)
        FaultInjection.unregister(root: s.ctx.rootPath)
        s.sync()
        #expect(s.mirrorContent("doc.txt") == "CCCC versão 3")
        #expect(s.store.issues(folderID: s.folder.id).isEmpty)
    }

    @Test("C-03: a origem é conferida durante a cópia e uma alteração a interrompe cedo")
    func sourceWatchDuringCopy() throws {
        let s = try Sandbox()
        s.write("a.bin", "conteúdo")
        let path = s.source + "/a.bin"
        let fd = open(path, O_RDONLY)
        defer { close(fd) }
        var st = stat()
        fstat(fd, &st)
        let w = SourceWatch(fd: fd, size: Int64(st.st_size), mtimeNs: TreeScanner.timespecNs(st.st_mtimespec),
                            ctimeNs: TreeScanner.timespecNs(st.st_ctimespec))
        let step = DestinationOps.sourceRecheckBytes
        #expect(w.stillUnchanged(after: step))
        rewriteKeepingDate(path, "CONTEÚDO")
        #expect(w.stillUnchanged(after: step + 1), "checked only every \(step) bytes")
        #expect(!w.stillUnchanged(after: 2 * step), "a change is caught at the next check")
        #expect(w.changed)
    }

    @Test("C-03: arquivo grande que mudou durante a cópia não é relido a cada evento antes da próxima tentativa")
    func bigBusyFileWaitsForItsRetry() throws {
        let s = try Sandbox()
        s.writeBytes("vm.img", size: 9 << 20, seed: 3)
        s.store.upsertIssue(folderID: s.folder.id, relativePath: "vm.img",
                            failure: SyncFailure(.busy, side: .source, detail: "changed during copy"))
        s.sync([SyncScope(path: "", recursive: false)])
        #expect(!s.mirrorHas("vm.img"), "not read again before its scheduled retry")
        #expect(s.store.issues(folderID: s.folder.id).first?.kind == .busy, "still shown as pending")
        // Retry time reached: copied.
        s.store.upsertIssue(folderID: s.folder.id, relativePath: "vm.img",
                            failure: SyncFailure(.busy, side: .source, detail: "changed during copy"), now: Date().addingTimeInterval(-3600))
        s.sync([SyncScope(path: "", recursive: false)])
        #expect(s.mirrorHas("vm.img"))
        #expect(s.store.issues(folderID: s.folder.id).isEmpty)
    }

    @Test("C-03: pendência de arquivo ocupado só pede atenção após horas, com explicação")
    func busyAttentionThreshold() {
        let id = UUID()
        var issue = Issue(folderID: id, relativePath: "log.txt", kind: .busy, message: "Aguardando o arquivo terminar de ser salvo.",
                          errno: 0, attempts: 50, firstSeen: Date().addingTimeInterval(-3600), lastAttempt: Date(), nextRetry: nil)
        #expect(!issue.needsAttention, "one hour of changes is still just pending")
        #expect(issue.displayMessage == issue.message)
        issue.firstSeen = Date().addingTimeInterval(-(RetryPolicy.busyAttentionAfter + 60))
        #expect(issue.needsAttention)
        #expect(issue.displayMessage.contains("cópia anterior foi preservada"))
        #expect(RetryPolicy.delay(for: .busy, attempts: 100) == 1800, "retries become sparse, never stop")
    }

    @Test("1.0.3: arquivo salvo repetidamente é tentado de novo assim que fica estável — o intervalo não cresce")
    func recentlySavedRetryDoesNotEscalate() throws {
        let s = try Sandbox()
        // Seen "saved less than 2 s ago" many times in a row (a document saved again and again while edited).
        for i in 0..<12 {
            s.write("doc.txt", "versão \(i)", age: 0)
            s.sync()
        }
        let issue = try #require(s.store.issues(folderID: s.folder.id).first { $0.relativePath == "doc.txt" })
        #expect(issue.kind == .busy)
        let wait = try #require(issue.nextRetry).timeIntervalSince(issue.lastAttempt)
        #expect(wait <= 3.1, "next attempt right after the file settles, not minutes later (was \(wait)s)")
        #expect(issue.attempts == 1, "not a failed attempt: nothing was read")
        #expect(!s.mirrorHas("doc.txt") || s.mirrorContent("doc.txt") != "versão 11", "nothing copied while it was changing")
        // A real failed attempt still backs off from the start of its schedule.
        let (_, changed) = s.store.upsertIssue(folderID: s.folder.id, relativePath: "doc.txt",
                                               failure: SyncFailure(.busy, side: .source, detail: "changed during copy"))
        #expect(changed.attempts == 2)
        #expect(abs(try #require(changed.nextRetry).timeIntervalSince(changed.lastAttempt) - 5) < 0.5)
        // Once stable it is copied and the issue resolved.
        s.write("doc.txt", "versão final", age: 10)
        s.sync()
        #expect(s.mirrorContent("doc.txt") == "versão final")
        #expect(s.store.issues(folderID: s.folder.id).isEmpty)
    }

    @Test("1.0.3: o app declara atividade enquanto há trabalho pendente executável (App Nap não atrasa cópias)")
    func activityWhilePending() {
        let now = Date()
        #expect(MirrorService.needsActivity(jobRunning: true, canRun: false, pendingWork: false, nextWake: nil, now: now))
        #expect(MirrorService.needsActivity(jobRunning: false, canRun: true, pendingWork: true, nextWake: nil, now: now),
                "changes waiting for their quiet period")
        #expect(MirrorService.needsActivity(jobRunning: false, canRun: true, pendingWork: false, nextWake: now.addingTimeInterval(3), now: now),
                "a retry due in seconds")
        #expect(!MirrorService.needsActivity(jobRunning: false, canRun: true, pendingWork: false, nextWake: now.addingTimeInterval(1800), now: now),
                "a retry far away: the app may nap (a file event wakes it)")
        #expect(!MirrorService.needsActivity(jobRunning: false, canRun: true, pendingWork: false, nextWake: nil, now: now), "idle")
        #expect(!MirrorService.needsActivity(jobRunning: false, canRun: false, pendingWork: true, nextWake: now, now: now),
                "device away or paused: nothing can run, no reason to stay awake")
    }

    @Test("1.0.3: só os escopos cobertos pelo trabalho saem da fila")
    func remainingDirtyRule() {
        let pending: Set<SyncScope> = [.init(path: "a", recursive: false), .init(path: "b", recursive: false),
                                       .init(path: "c/d", recursive: false), .init(path: "c", recursive: true)]
        #expect(MirrorService.remainingDirty(pending, after: [.init(path: "a", recursive: false)])
                == [.init(path: "b", recursive: false), .init(path: "c/d", recursive: false), .init(path: "c", recursive: true)])
        #expect(MirrorService.remainingDirty(pending, after: [.init(path: "c", recursive: true)])
                == [.init(path: "a", recursive: false), .init(path: "b", recursive: false)], "a recursive scope covers what is below it")
        #expect(MirrorService.remainingDirty(pending, after: [.init(path: "c", recursive: false)]).count == 4,
                "a non-recursive scope does not cover the recursive one nor subfolders")
        #expect(MirrorService.remainingDirty(pending, after: [.full]).isEmpty)
        #expect(MirrorService.remainingDirty([.init(path: "ab", recursive: false)], after: [.init(path: "a", recursive: true)]).count == 1,
                "prefix of a name is not a parent folder")
    }

    // MARK: C-05 mass deletion without local history

    @Test("C-05: exclusão de uma pasta inteira é retida mesmo sem o histórico local (banco recriado)")
    func massDeletionWithoutHistory() throws {
        let s = try Sandbox()
        for i in 0..<300 { s.write("Projetos/arquivo \(i).txt", "\(i)") }
        s.write("leia-me.txt", "x")
        s.sync()
        #expect(s.store.stats(folderID: s.folder.id).fileCount == 0, "no history, as after a database reset")
        s.remove("Projetos")
        let o = s.sync()
        #expect(o.heldDeletion?.count == 300)
        #expect(s.mirrorHas("Projetos/arquivo 0.txt"), "nothing deleted")
    }

    // MARK: C-06 integrity audit

    @Test("C-06: ordem de percurso da verificação (arquivos antes de subpastas; bytes do nome)")
    func traversalOrder() {
        let order = ["a.txt", "b.txt", "A/z.txt", "A/B/a.txt", "a/x.txt", "a/y/k.txt"]
        for i in order.indices {
            #expect(IntegrityAuditor.traversalOrderLE(order[i], order[i]))
            for j in order.indices where j > i {
                #expect(IntegrityAuditor.traversalOrderLE(order[i], order[j]), "\(order[i]) ≤ \(order[j])")
                #expect(!IntegrityAuditor.traversalOrderLE(order[j], order[i]), "\(order[j]) > \(order[i])")
            }
        }
    }

    @Test("C-06: retomada pelo caminho: arquivos incluídos ou removidos no meio não fazem pular nem repetir")
    func auditResumeByPath() throws {
        let s = try Sandbox()
        for i in 0..<10 { s.write("d\(i)/f.txt", "\(i)") }
        s.sync()
        let yield = CancellationToken()
        yield.cancel(.superseded)
        let r1 = IntegrityAuditor(folder: s.folder, ctx: s.ctx, store: s.store, progress: s.progress, cancel: CancellationToken(), yield: yield).run()
        #expect(r1.filesChecked == 1)
        #expect(r1.lastCompleted == "d0/f.txt")
        #expect(r1.cancelled == .superseded)
        s.write("a-novo.txt", "n")   // before the resume point: verified in the next round
        s.write("d5/g.txt", "g")     // after it: verified now
        s.remove("d9")
        s.sync()
        let r2 = IntegrityAuditor(folder: s.folder, ctx: s.ctx, store: s.store, progress: s.progress, cancel: CancellationToken(),
                                  resumeAfter: r1.lastCompleted).run()
        #expect(r2.finished)
        #expect(r2.filesChecked == 9, "d1…d8 plus d5/g.txt")
        #expect(r2.lastCompleted == "d8/f.txt")
    }

    @Test("C-06: pedido para ceder a vez não interrompe um arquivo grande no meio")
    func auditYieldsBetweenFiles() throws {
        let s = try Sandbox()
        s.writeBytes("grande.bin", size: 24 << 20)
        s.write("pequeno.txt", "p")
        s.sync()
        let yield = CancellationToken()
        yield.cancel(.superseded)
        let r = IntegrityAuditor(folder: s.folder, ctx: s.ctx, store: s.store, progress: s.progress, cancel: CancellationToken(), yield: yield).run()
        #expect(r.filesChecked == 1)
        #expect(r.bytesChecked == 24 << 20, "the big file was verified entirely")
        #expect(r.lastCompleted == "grande.bin")
    }

    @Test("C-06: o ponto de retomada é gravado periodicamente durante a verificação")
    func auditCheckpoints() throws {
        let s = try Sandbox()
        for i in 0..<5 { s.write("f\(i).txt", "\(i)") }
        s.sync()
        let seen = OSAllocatedUnfairLock<[String]>(initialState: [])
        let r = IntegrityAuditor(folder: s.folder, ctx: s.ctx, store: s.store, progress: s.progress, cancel: CancellationToken(),
                                 checkpointInterval: 0) { partial in seen.withLock { $0.append(partial.lastCompleted ?? "") } }.run()
        #expect(r.finished)
        #expect(seen.withLock { $0 } == ["f0.txt", "f1.txt", "f2.txt", "f3.txt", "f4.txt"])
    }

    @Test("C-06: reparo que falha não vira falso 'sincronizado'; a sincronização comum recopia depois")
    func failedRepairIsRetriedHonestly() throws {
        let s = try Sandbox()
        s.write("nota.txt", "original")
        s.sync()
        rewriteKeepingDate(s.mirror + "/nota.txt", "ORIGINAL") // silent change on the device, same size and date
        FaultInjection.register(root: s.ctx.rootPath) { point, _ in
            point == .install ? SyncFailure(.transient, side: .destination, errno: EBUSY, detail: "injected install failure") : nil
        }
        defer { FaultInjection.unregister(root: s.ctx.rootPath) }
        let r = IntegrityAuditor(folder: s.folder, ctx: s.ctx, store: s.store, progress: s.progress, cancel: CancellationToken()).run()
        #expect(r.mismatches == ["nota.txt"])
        #expect(r.repaired == 0)
        #expect(mtimeNs(s.mirror + "/nota.txt") == IntegrityAuditor.divergentCopyMtimeNs, "the wrong copy is marked as different")
        // A sync while the problem persists does not claim success.
        s.sync()
        func resolvedLogged() -> Bool {
            s.store.activities(ActivityFilter(kinds: [.issueResolved], limit: 50)).contains { $0.relativePath == "nota.txt" }
        }
        #expect(!resolvedLogged())
        #expect(s.mirrorContent("nota.txt") == "ORIGINAL")
        #expect(s.store.issues(folderID: s.folder.id).contains { $0.relativePath == "nota.txt" })
        FaultInjection.unregister(root: s.ctx.rootPath)
        s.sync()
        #expect(s.mirrorContent("nota.txt") == "original")
        #expect(resolvedLogged(), "reported as synchronized only after the copy really happened")
        #expect(s.store.issues(folderID: s.folder.id).isEmpty)
    }

    // MARK: C-07 same size and date

    @Test("C-07: conteúdo reescrito com mesmo tamanho e data é detectado na reconciliação seguinte (APFS)")
    func sameSizeSameDateRewriteDetected() throws {
        let s = try Sandbox()
        s.write("planilha.csv", "1;2;3")
        s.write("outro.txt", "o")
        s.sync()
        rewriteKeepingDate(s.source + "/planilha.csv", "4;5;6")
        let o = s.sync()
        #expect(o.updated == 1)
        #expect(s.mirrorContent("planilha.csv") == "4;5;6")
        // Metadata-only change (ctime advances, content equal): compared once, then not again.
        setxattr(s.source + "/outro.txt", "com.mirror.test", "v", 1, 0, 0)
        func checks() -> Int { s.store.techEntries(limit: 5000).filter { $0.message.contains("change-time check") }.count }
        let before = checks()
        s.sync()
        #expect(checks() == before + 1)
        s.sync()
        #expect(checks() == before + 1, "the copy was stamped: no repeated hashing")
        #expect(s.mirrorContent("outro.txt") == "o")
    }

    @Test("C-07: em exFAT/FAT32 a detecção por ctime fica desligada; a verificação de integridade detecta e corrige")
    func changeTimeDisabledWithoutTrustworthyCtime() throws {
        let s = try Sandbox(caps: FileSystemCapabilities(type: "exfat", caseSensitive: false))
        s.write("planilha.csv", "1;2;3")
        s.sync()
        rewriteKeepingDate(s.source + "/planilha.csv", "4;5;6")
        s.sync()
        #expect(s.mirrorContent("planilha.csv") == "1;2;3", "documented limitation on formats without ctime")
        let r = IntegrityAuditor(folder: s.folder, ctx: s.ctx, store: s.store, progress: s.progress, cancel: CancellationToken()).run()
        #expect(r.repaired == 1)
        #expect(s.mirrorContent("planilha.csv") == "4;5;6")
    }

    @Test("C-07: regra do ctime — só origem alterada depois da cópia; ctime no futuro é ignorado")
    func changeTimeRule() {
        let now = Int64(Date().timeIntervalSince1970 * 1e9)
        func e(_ ctime: Int64, size: Int64 = 10, flags: UInt32 = 0) -> DirEntry {
            DirEntry(name: "a", kind: .file, size: size, mtimeNs: 1, flags: flags, ctimeNs: ctime)
        }
        #expect(SyncRunner.isChangeTimeSuspect(src: e(now - 10), dst: e(now - 20), nowNs: now))
        #expect(!SyncRunner.isChangeTimeSuspect(src: e(now - 20), dst: e(now - 10), nowNs: now), "copy written after the last change")
        #expect(!SyncRunner.isChangeTimeSuspect(src: e(now + 86_400_000_000_000), dst: e(now - 10), nowNs: now), "clock moved back")
        #expect(!SyncRunner.isChangeTimeSuspect(src: e(now - 10, size: 0), dst: e(now - 20, size: 0), nowNs: now), "empty files cannot differ")
        #expect(!SyncRunner.isChangeTimeSuspect(src: e(now - 10, flags: DirEntry.datalessFlag), dst: e(now - 20), nowNs: now), "never downloads")
        #expect(!SyncRunner.isChangeTimeSuspect(src: e(now - 10), dst: e(0), nowNs: now), "unknown ctime")
    }

    // MARK: simulation finding (seed 121): parent renamed while a subfolder is unreadable

    @Test("Pasta renomeada com subpasta ilegível: as cópias da subpasta são levadas junto, nunca apagadas")
    func renamedParentWithUnreadableChild() throws {
        let s = try Sandbox()
        s.write("X/nota.txt", "nota")
        s.write("X/B/Leia-me", "conteúdo antigo")
        s.sync()
        try FileManager.default.moveItem(atPath: s.source + "/X", toPath: s.source + "/A")
        chmod(s.source + "/A/B", 0o000)
        defer { chmod(s.source + "/A/B", 0o755) }
        let o = s.sync()
        #expect(o.renamed == 1, "the mirror folder is renamed, not recreated")
        #expect(o.deleted == 0)
        #expect(FileManager.default.contents(atPath: s.mirror + "/A/B/Leia-me") == Data("conteúdo antigo".utf8),
                "the copies under the unreadable folder move with their parent and are kept as they were")
        #expect(!FileManager.default.fileExists(atPath: s.mirror + "/X"))
        #expect(!s.store.issues(folderID: s.folder.id).isEmpty, "the unreadable folder is reported")
        chmod(s.source + "/A/B", 0o755)
        s.sync()
        #expect(s.treesMatch().isEmpty)
    }

    @Test("1.0.4: outro dispositivo no mesmo caminho e com o mesmo st_dev nunca recebe substituições, movimentos ou exclusões")
    func identityCheckedBeforeDestructiveOps() throws {
        let s = try Sandbox()
        let token = UUID()
        let marker = s.root + "/.mirror/volume.json"
        func writeMarker(_ t: UUID) throws {
            try #"{"app":"Mirror","token":"\#(t.uuidString)"}"#.write(toFile: marker, atomically: true, encoding: .utf8)
        }
        try writeMarker(token)
        s.ctx.markerToken = token
        s.write("a.txt", "versão 1")
        s.write("b.txt", "b")
        s.sync()
        #expect(s.mirrorContent("a.txt") == "versão 1")

        // The "device" now carries another installation's marker: same mount path, same st_dev.
        try writeMarker(UUID())
        let ops = DestinationOps(ctx: s.ctx, progress: s.progress, cancel: CancellationToken())
        s.write("a.txt", "versão 2")
        #expect(throws: SyncFailure.self) { try ops.copyFile(from: s.source + "/a.txt", to: s.mirror + "/a.txt") }
        #expect(throws: SyncFailure.self) { try ops.remove(s.mirror + "/b.txt") }
        #expect(throws: SyncFailure.self) { try ops.move(s.mirror + "/b.txt", to: s.mirror + "/c.txt") }
        #expect(s.mirrorContent("a.txt") == "versão 1", "existing copy not replaced")
        #expect(s.mirrorHas("b.txt") && !s.mirrorHas("c.txt"), "nothing deleted or moved")
        #expect(((try? FileManager.default.contentsOfDirectory(atPath: s.root + "/.mirror/tmp")) ?? []).isEmpty, "no temporary left")

        // A whole job on the foreign device stops before touching anything.
        s.remove("b.txt")
        let outcome = s.sync()
        if case .aborted(let f) = outcome.end { #expect(f.kind == .destinationLost) } else { Issue.record("job not aborted: \(outcome.end)") }
        #expect(s.mirrorHas("b.txt"))
    }
}

// MARK: - Service level (disk images)

private let diskTestsEnabled = ProcessInfo.processInfo.environment["MIRROR_DISK_TESTS"] != nil

@Suite("Homologação 1.0.2 com imagens de disco", .serialized, .enabled(if: diskTestsEnabled))
struct HomologationDiskTests {
    @Test("C-01: disco que não responde não paralisa o serviço; recuperação automática; encerramento com prazo", .timeLimit(.minutes(3)))
    func hungDisk() throws {
        let h = try ServiceHarness(healthInterval: 1, deviceTimeout: 1)
        let img = try DiskImage(fs: "APFS", name: "MirrorHG-\(Int.random(in: 1000...9999))", in: h.base)
        let mp = img.mountPath!
        h.volumes.set([mp])
        h.service.start()
        h.write("a.txt", "a")
        h.choose(mp)
        _ = h.add(h.source)
        h.waitFor("synced") { $0.overall == .synced }

        h.volumes.hang()
        h.service.refreshVolumes()
        var snap = h.waitFor("not responding", timeout: 15) { $0.device?.problem == .notResponding }
        #expect(snap.overall == .attention)
        // The control queue answers at once, commands are accepted, and no call piles up behind the stuck one.
        let callsWhileHung = h.volumes.calls
        for _ in 0..<20 {
            let t = Date()
            _ = h.service.currentSnapshot()
            #expect(Date().timeIntervalSince(t) < 1)
            h.service.refreshVolumes()
            h.service.syncNow()
        }
        Thread.sleep(forTimeInterval: 3)
        #expect(h.volumes.calls == callsWhileHung, "while one call is stuck, no other enters the disk")
        // Changes keep being noticed meanwhile and are copied after recovery.
        h.write("durante.txt", "d", age: 5)
        h.volumes.release()
        snap = h.waitFor("recovered by itself", timeout: 30) { $0.overall == .synced && $0.device?.isConnected == true }
        #expect(FileManager.default.fileExists(atPath: mp + "/Mirror/Trabalho/durante.txt"))
        let messages = h.service.store.activities(ActivityFilter(limit: 200)).map(\.message)
        #expect(messages.contains(DestinationProblem.notResponding.message))
        #expect(messages.contains { $0.contains("voltou a responder") })

        // Quitting while a disk call is stuck takes a bounded time.
        h.volumes.hang()
        h.service.refreshVolumes()
        h.waitFor("not responding again", timeout: 15) { $0.device?.problem == .notResponding }
        let t = Date()
        h.service.stop()
        #expect(Date().timeIntervalSince(t) < 10, "stop() never waits without a limit")
        h.volumes.release()
        // The service never starts processes of its own. (Other suites run `hdiutil` in parallel: those are
        // identified by their executable and are not the service's.)
        var pids = [pid_t](repeating: 0, count: 256)
        let n = Int(proc_listchildpids(getpid(), &pids, Int32(pids.count * MemoryLayout<pid_t>.size)))
        let others = pids.prefix(max(0, n)).compactMap { pid -> String? in
            var buf = [CChar](repeating: 0, count: 4096)
            let len = Int(proc_pidpath(pid, &buf, UInt32(buf.count)))
            guard len > 0 else { return nil }
            let path = String(decoding: buf.prefix(len).map { UInt8(bitPattern: $0) }, as: UTF8.self)
            return path.hasSuffix("/hdiutil") ? nil : path
        }
        #expect(others.isEmpty, "child processes: \(others)")
    }

    @Test("C-02: trabalho preso numa chamada do sistema: no máximo um worker abandonado; recuperação quando volta", .timeLimit(.minutes(3)))
    func stuckWorkerIsBounded() throws {
        let h = try ServiceHarness(healthInterval: 0.5, deviceTimeout: 5,
                                   limits: HealthMonitor.Limits(stallTimeout: 1, abandonGrace: 1, stagnationTimeout: 60))
        let img = try DiskImage(fs: "APFS", name: "MirrorSW-\(Int.random(in: 1000...9999))", in: h.base)
        let mp = img.mountPath!
        h.volumes.set([mp])
        h.service.start()
        h.write("a.txt", "a")
        h.choose(mp)
        _ = h.add(h.source)
        h.waitFor("synced") { $0.overall == .synced }

        let root = DestinationGuard.realPath(mp + "/Mirror")!
        let release = DispatchSemaphore(value: 0)
        let stuck = OSAllocatedUnfairLock(initialState: 0)
        FaultInjection.register(root: root) { point, path in
            if point == .copyData, path.hasSuffix("preso.txt") {
                stuck.withLock { $0 += 1 }
                release.wait(); release.signal() // a system call that ignores cancellation
            }
            return nil
        }
        defer { FaultInjection.unregister(root: root) }
        h.write("preso.txt", "p", age: 5)
        h.waitFor("second stuck job: device shown as not responding", timeout: 60) { $0.device?.problem == .notResponding }
        Thread.sleep(forTimeInterval: 4)
        #expect(stuck.withLock { $0 } == 2, "one abandoned worker at most: no third thread")
        release.signal()
        h.waitFor("recovered", timeout: 60) { $0.overall == .synced && $0.device?.isConnected == true }
        #expect(FileManager.default.fileExists(atPath: mp + "/Mirror/Trabalho/preso.txt"))
        h.service.stop()
    }

    @Test("C-04: configuração restaurada do backup — exclusões aguardam até a pasta ser conferida ou confirmada", .timeLimit(.minutes(3)))
    func restoredConfigurationHoldsDeletions() throws {
        let h = try ServiceHarness()
        let img = try DiskImage(fs: "APFS", name: "MirrorCF-\(Int.random(in: 1000...9999))", in: h.base)
        let mp = img.mountPath!
        let mirror = mp + "/Mirror/Trabalho"
        h.volumes.set([mp])
        h.service.start()
        for n in ["a", "b", "c"] { h.write("\(n).txt", n) }
        h.choose(mp)
        _ = h.add(h.source)
        h.service.setMassDeletionPolicy(.default) // one more save: the backup now holds the folder too
        h.waitFor("synced") { $0.overall == .synced }
        let support = h.base + "/support"
        func damageConfig() throws { try "{ danificado".write(toFile: support + "/config.json", atomically: true, encoding: .utf8) }

        // (a) Restored, and nothing to delete: the first full pass ends the review by itself.
        try damageConfig()
        try h.relaunch()
        var snap = h.waitFor("synced after restore") { $0.overall == .synced }
        #expect(snap.startupWarning?.contains("cópia de segurança") == true)
        try FileManager.default.removeItem(atPath: h.source + "/a.txt")
        #expect(h.waitForFile(mirror + "/a.txt", exists: false), "review ended: ordinary deletions go through")

        // (b) Restored while the source lost a file: the deletion waits for the user.
        try damageConfig()
        try FileManager.default.removeItem(atPath: h.source + "/b.txt")
        try h.relaunch()
        snap = h.waitFor("deletion held for review") { $0.folders.first?.status == .needsConfirmation }
        #expect(snap.message.contains("cópia de segurança"))
        #expect(FileManager.default.fileExists(atPath: mirror + "/b.txt"), "nothing deleted on the word of the restored configuration")
        let aside = try FileManager.default.contentsOfDirectory(atPath: support).filter { $0.hasPrefix("config.unreadable-") }
        #expect(aside.count == 2, "each damaged file preserved")
        h.service.confirmDeletions(snap.folders[0].id)
        h.waitFor("synced after confirmation") { $0.overall == .synced }
        #expect(!FileManager.default.fileExists(atPath: mirror + "/b.txt"))
        #expect(FileManager.default.fileExists(atPath: mirror + "/c.txt"))
        h.service.stop()
    }

    @Test("1.0.3: um trabalho de nova tentativa não descarta alterações que ainda aguardavam o intervalo de silêncio")
    func retryJobKeepsPendingEvents() throws {
        // Long quiet period, so the change below is still waiting when the retry of another file falls due.
        let h = try ServiceHarness(debounce: 5, maxDebounce: 10)
        let img = try DiskImage(fs: "APFS", name: "MirrorRQ-\(Int.random(in: 1000...9999))", in: h.base)
        let mp = img.mountPath!
        let mirror = mp + "/Mirror/Trabalho"
        h.volumes.set([mp])
        h.service.start()
        h.write("a/pendente.txt", "a")
        h.choose(mp)
        _ = h.add(h.source)
        h.waitFor("synced", timeout: 60) { $0.overall == .synced }
        let folder = h.service.currentSnapshot().folders[0].id
        // A pending item in a/ whose retry falls due in ~2.5 s…
        h.service.store.upsertIssue(folderID: folder, relativePath: "a/pendente.txt",
                                    failure: SyncFailure(.busy, side: .source, detail: "test", retryAfter: 2.5))
        // …and, meanwhile, a change in b/ that waits 5 s of quiet before being copied.
        h.write("b/novo.txt", "conteúdo novo")
        #expect(h.waitForFile(mirror + "/b/novo.txt", timeout: 20),
                "the change in b/ is copied after its quiet period, not dropped by the retry job of a/")
        h.waitFor("synced again", timeout: 30) { $0.overall == .synced && $0.issues.isEmpty }
    }

    @Test("1.0.4: ejeção exige pausa e preserva a cópia durante a transferência", .timeLimit(.minutes(4)))
    func ejectDuringLargeReplace() throws {
        let h = try ServiceHarness(approveUnmounts: true)
        let img = try DiskImage(fs: "APFS", name: "MirrorEJ-\(Int.random(in: 1000...9999))", sizeMB: 1400, in: h.base)
        var mp = img.mountPath!
        h.volumes.set([mp])
        h.service.start()
        // Version 1 (small) mirrored first.
        let big = h.source + "/grande.bin"
        let v1 = h.base + "/v1.bin"
        func writeBig(_ path: String, megabytes: Int, seed: UInt8) {
            var block = [UInt8](repeating: 0, count: 1 << 20)
            for i in block.indices { block[i] = UInt8(truncatingIfNeeded: i &* 31 &+ Int(seed) &* 7) }
            FileManager.default.createFile(atPath: path, contents: nil)
            let fh = FileHandle(forWritingAtPath: path)!
            for i in 0..<megabytes { block[0] = UInt8(truncatingIfNeeded: i); fh.write(Data(block)) }
            try? fh.close()
            let t = Date().addingTimeInterval(-60).timeIntervalSince1970
            var times = [timespec(tv_sec: Int(t), tv_nsec: 0), timespec(tv_sec: Int(t), tv_nsec: 0)]
            utimensat(AT_FDCWD, path, &times, 0)
        }
        writeBig(v1, megabytes: 8, seed: 1)
        try FileManager.default.copyItem(atPath: v1, toPath: big)
        h.choose(mp)
        _ = h.add(h.source)
        h.waitFor("v1 mirrored", timeout: 60) { $0.overall == .synced }
        #expect(FileManager.default.contentsEqual(atPath: mp + "/Mirror/Trabalho/grande.bin", andPath: v1))

        let denied = Process()
        denied.executableURL = URL(fileURLWithPath: "/usr/sbin/diskutil")
        denied.arguments = ["unmount", mp]
        denied.standardOutput = FileHandle.nullDevice
        denied.standardError = FileHandle.nullDevice
        try denied.run()
        denied.waitUntilExit()
        try #require(denied.terminationStatus != 0)
        #expect(h.service.currentSnapshot().device?.isConnected == true)

        // Version 2 (large): wait until its copy is under way, then ask for the eject like Finder/diskutil do.
        let v2tmp = h.base + "/v2.bin"
        writeBig(v2tmp, megabytes: 1000, seed: 2)
        #expect(rename(v2tmp, big) == 0)
        let tmpDir = mp + "/Mirror/.mirror/tmp"
        let deadline = Date().addingTimeInterval(60)
        var copying = false
        while Date() < deadline, !copying {
            let partial = ((try? FileManager.default.contentsOfDirectory(atPath: tmpDir)) ?? []).filter { $0.hasSuffix(".partial") }
            copying = partial.contains { ((try? FileManager.default.attributesOfItem(atPath: tmpDir + "/" + $0)[.size] as? Int) ?? 0) > 20 << 20 }
            if !copying { Thread.sleep(forTimeInterval: 0.02) }
        }
        #expect(copying, "copy of version 2 started")
        func same(_ a: String, _ b: String) -> Bool { // cmp: FileManager.contentsEqual is very slow on 1 GB
            let c = Process()
            c.executableURL = URL(fileURLWithPath: "/usr/bin/cmp")
            c.arguments = ["-s", a, b]
            guard (try? c.run()) != nil else { return false }
            c.waitUntilExit()
            return c.terminationStatus == 0
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/diskutil")
        p.arguments = ["unmount", mp] // not forced: fails if anything keeps the volume busy
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        h.service.setPaused(true)
        h.waitFor("paused and copy stopped") { $0.isPaused && $0.progress == nil }
        #expect(FileManager.default.contentsEqual(atPath: mp + "/Mirror/Trabalho/grande.bin", andPath: v1))
        let t0 = Date()
        try p.run()
        p.waitUntilExit()
        let ejectTime = Date().timeIntervalSince(t0)
        #expect(p.terminationStatus == 0, "eject not blocked by the copy in progress")
        #expect(ejectTime < 8, "released quickly (\(ejectTime)s)")
        let snap = h.waitFor("ejected state") { $0.overall == .waitingDevice && $0.deviceEjected }
        #expect(snap.title == "Dispositivo ejetado")
        #expect(snap.message.contains("ejetado"))
        let history = h.service.store.activities(ActivityFilter(limit: 50)).map(\.message)
        #expect(history.contains { $0.contains("ejetado") }, "eject recorded in the history")
        #expect(!history.contains { $0.contains("desconectado") }, "not reported as an unexpected disconnection")
        #expect(snap.issues.isEmpty, "no error")
        h.volumes.set([]) // the service must not see the image again until the checks below are done

        // Reconnected: before the service sees it, the device holds version 1 intact and no partial file.
        try img.attach()
        mp = img.mountPath!
        #expect(FileManager.default.contentsEqual(atPath: mp + "/Mirror/Trabalho/grande.bin", andPath: v1), "previous copy intact")
        let leftovers = ((try? FileManager.default.contentsOfDirectory(atPath: mp + "/Mirror/.mirror/tmp")) ?? [])
        #expect(leftovers.isEmpty, "the interrupted copy left no temporary file: \(leftovers)")
        h.volumes.set([mp])
        h.waitFor("reconnected and still paused") { $0.device?.isConnected == true && $0.isPaused }
        h.service.setPaused(false)
        h.waitFor("resumed and synced", timeout: 120) { $0.overall == .synced && !$0.deviceEjected }
        #expect(same(mp + "/Mirror/Trabalho/grande.bin", big), "version 2 mirrored after reconnection")
        h.service.stop()
    }

}
