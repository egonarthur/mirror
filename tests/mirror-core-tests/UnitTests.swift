import Foundation
import Testing
@testable import MirrorCore

private func file(_ name: String, size: Int64 = 10, mtime: Int64 = 1_000_000_000_000, mode: UInt16 = 0o644, flags: UInt32 = 0) -> DirEntry {
    DirEntry(name: name, kind: .file, size: size, mtimeNs: mtime, mode: mode, flags: flags)
}
private func dir(_ name: String) -> DirEntry { DirEntry(name: name, kind: .directory, mode: 0o755) }
private let apfsCI = FileSystemCapabilities(type: "apfs", caseSensitive: false)
private func ctx(_ caps: FileSystemCapabilities = apfsCI, excl: [String] = [], dir: String = "") -> PlanContext {
    PlanContext(caps: caps, exclusions: ExclusionMatcher(excl), directory: dir)
}

@Suite("Planner (função pura)")
struct PlannerTests {
    @Test func identicalIsNoOp() {
        let p = Planner.diff(source: DirListing(entries: [file("a"), dir("d")]), destination: DirListing(entries: [file("a"), dir("d")]), context: ctx())
        #expect(p.isNoOp)
        #expect(p.existingDirs.count == 1)
    }

    @Test func incompleteSourceNeverDeletes() {
        let p = Planner.diff(source: DirListing(entries: [file("a")], complete: false),
                             destination: DirListing(entries: [file("a"), file("b"), dir("c")]), context: ctx())
        #expect(p.deletions.isEmpty)
    }

    @Test func unreadableNameProtectsCounterpart() {
        let failure = SyncFailure(.sourcePermission, side: .source, detail: "x")
        let p = Planner.diff(source: DirListing(entries: [], complete: true, unreadable: [("b", failure)]),
                             destination: DirListing(entries: [file("b")]), context: ctx())
        #expect(p.deletions.isEmpty)
    }

    @Test func mtimeToleranceFollowsFormat() {
        let exfat = FileSystemCapabilities(type: "exfat", caseSensitive: false)
        let src = file("a", mtime: 1_000_000_009_999_999), dst = file("a", mtime: 1_000_000_000_000_000)
        #expect(Planner.diff(source: DirListing(entries: [src]), destination: DirListing(entries: [dst]), context: ctx(exfat)).updates.isEmpty)
        #expect(Planner.diff(source: DirListing(entries: [src]), destination: DirListing(entries: [dst]), context: ctx(apfsCI)).updates.count == 1)
    }

    @Test func caseCollisionOnInsensitiveDestination() {
        let p = Planner.diff(source: DirListing(entries: [file("Readme"), file("README")]), destination: DirListing(entries: []), context: ctx())
        #expect(p.copies.count == 1)
        #expect(p.issues.count == 1 && p.issues[0].failure.kind == .incompatible)
        let cs = FileSystemCapabilities(type: "apfs", caseSensitive: true)
        #expect(Planner.diff(source: DirListing(entries: [file("Readme"), file("README")]), destination: DirListing(entries: []), context: ctx(cs)).copies.count == 2)
    }

    @Test func caseRename() {
        let p = Planner.diff(source: DirListing(entries: [file("README")]), destination: DirListing(entries: [file("readme")]), context: ctx())
        #expect(p.caseRenames == [.init(from: "readme", to: "README")])
        #expect(p.deletions.isEmpty && p.copies.isEmpty)
    }

    @Test func unicodeNormalizationIsNotARename() {
        let nfc = "café".precomposedStringWithCanonicalMapping, nfd = "café".decomposedStringWithCanonicalMapping
        let p = Planner.diff(source: DirListing(entries: [file(nfd)]), destination: DirListing(entries: [file(nfc)]), context: ctx())
        #expect(p.isNoOp)
    }

    @Test func fat32SizeLimit() {
        let fat = FileSystemCapabilities(type: "msdos", caseSensitive: false)
        let p = Planner.diff(source: DirListing(entries: [file("big.iso", size: 5_000_000_000)]),
                             destination: DirListing(entries: [file("big.iso", size: 10)]), context: ctx(fat))
        #expect(p.copies.isEmpty && p.updates.isEmpty && p.deletions.isEmpty)
        #expect(p.issues.first?.failure.kind == .incompatible)
    }

    @Test func appleDoubleIgnoredOnNonNativeFormats() {
        let exfat = FileSystemCapabilities(type: "exfat", caseSensitive: false)
        let p = Planner.diff(source: DirListing(entries: [file("a.txt")]), destination: DirListing(entries: [file("a.txt"), file("._a.txt")]), context: ctx(exfat))
        #expect(p.isNoOp)
        let apfs = Planner.diff(source: DirListing(entries: [file("a.txt")]), destination: DirListing(entries: [file("a.txt"), file("._a.txt")]), context: ctx())
        #expect(apfs.deletions.map(\.name) == ["._a.txt"])
    }

    @Test func datalessIsPreservedAndNeverDownloaded() {
        let p = Planner.diff(source: DirListing(entries: [file("nuvem.pdf", size: 999, flags: DirEntry.datalessFlag)]),
                             destination: DirListing(entries: [file("nuvem.pdf")]), context: ctx())
        #expect(p.updates.isEmpty && p.deletions.isEmpty && p.copies.isEmpty)
        #expect(p.issues.first?.failure.kind == .notMaterialized)
    }

    @Test func typeChanges() {
        let p = Planner.diff(source: DirListing(entries: [dir("x"), file("y")]), destination: DirListing(entries: [file("x"), dir("y")]), context: ctx())
        #expect(p.replaceNow.map(\.src.name) == ["x"])
        #expect(p.replaceAfterDeletion.map(\.src.name) == ["y"])
    }

    @Test func modeDifferenceIsMetadataOnly() {
        let p = Planner.diff(source: DirListing(entries: [file("a", mode: 0o600)]), destination: DirListing(entries: [file("a", mode: 0o644)]), context: ctx())
        #expect(p.modeFixes.count == 1 && p.updates.isEmpty)
        let exfat = FileSystemCapabilities(type: "exfat", caseSensitive: false)
        #expect(Planner.diff(source: DirListing(entries: [file("a", mode: 0o600)]), destination: DirListing(entries: [file("a", mode: 0o777)]), context: ctx(exfat)).isNoOp)
    }

    @Test func specialFilesIgnored() {
        let p = Planner.diff(source: DirListing(entries: [DirEntry(name: "sock", kind: .other)]), destination: DirListing(entries: []), context: ctx())
        #expect(p.isNoOp && p.ignoredSpecial == ["sock"])
    }
}

@Suite("Regras auxiliares")
struct RulesTests {
    @Test func exclusionPatterns() {
        let m = ExclusionMatcher(["node_modules/", "*.TMP", "build/cache", "# comentário", ""])
        #expect(m.isExcluded(relativePath: "a/node_modules", name: "node_modules", isDirectory: true))
        #expect(!m.isExcluded(relativePath: "node_modules", name: "node_modules", isDirectory: false))
        #expect(m.isExcluded(relativePath: "x/y.tmp", name: "y.tmp", isDirectory: false))
        #expect(m.isExcluded(relativePath: "build/cache", name: "cache", isDirectory: true))
        #expect(!m.isExcluded(relativePath: "other/build/cache", name: "cache", isDirectory: true))
        #expect(ExclusionMatcher.validate("*") != nil)
        #expect(ExclusionMatcher.validate("node_modules") == nil)
        #expect(MirrorService.isInsideExcluded("a/node_modules/b/c", m))
        #expect(!MirrorService.isInsideExcluded("a/b/c", m))
    }

    @Test func scopeCoalescing() {
        let s = SyncScope.coalesce([.init(path: "a/b", recursive: false), .init(path: "a", recursive: true),
                                    .init(path: "c", recursive: false), .init(path: "c", recursive: true), .init(path: "ab", recursive: false)])
        #expect(s == [.init(path: "a", recursive: true), .init(path: "c", recursive: true), .init(path: "ab", recursive: false)])
        #expect(SyncScope.coalesce([.full, .init(path: "x", recursive: false)]) == [.full])
        #expect(SyncScope(path: "a", recursive: false).covers(issuePath: "a/f"))
        #expect(!SyncScope(path: "a", recursive: false).covers(issuePath: "a/b/f"))
    }

    @Test func massDeletionPolicy() {
        let p = MassDeletionPolicy.default
        #expect(!p.requiresConfirmation(deleting: 5, mirrorFileCount: 40))
        #expect(p.requiresConfirmation(deleting: 21, mirrorFileCount: 40))
        #expect(!p.requiresConfirmation(deleting: 10, mirrorFileCount: 10)) // tiny mirrors: no barrier by fraction
        #expect(p.requiresConfirmation(deleting: 1001, mirrorFileCount: 1_000_000))
        #expect(!MassDeletionPolicy(enabled: false).requiresConfirmation(deleting: 1_000_000, mirrorFileCount: 1))
    }

    @Test func retryPolicyIsBounded() {
        #expect(RetryPolicy.delay(for: .busy, attempts: 1) == 3)
        #expect(RetryPolicy.delay(for: .transient, attempts: 100) == 3600)
        #expect(RetryPolicy.delay(for: .incompatible, attempts: 1) == nil)
        #expect(RetryPolicy.needsAttention(kind: .transient, attempts: 8, since: Date()))
        #expect(!RetryPolicy.needsAttention(kind: .busy, attempts: 50, since: Date()))
        #expect(!RetryPolicy.needsAttention(kind: .busy, attempts: 1, since: Date().addingTimeInterval(-3600)), "an hour of changes is only pending")
        #expect(RetryPolicy.needsAttention(kind: .busy, attempts: 1, since: Date().addingTimeInterval(-7 * 3600)))
    }

    @Test func errnoClassification() {
        #expect(SyncFailure.from(errno: ENOENT, side: .source, detail: "").kind == .sourceVanished)
        #expect(SyncFailure.from(errno: ENOSPC, side: .destination, detail: "").kind == .destinationFull)
        #expect(SyncFailure.from(errno: EACCES, side: .source, detail: "").kind == .sourcePermission)
        #expect(SyncFailure.from(errno: EFBIG, side: .destination, detail: "").kind == .incompatible)
        #expect(SyncFailure.from(errno: EIO, side: .destination, detail: "").kind == .ioError)
        #expect(FailureClass.destinationLost.isGlobal && !FailureClass.busy.isGlobal)
    }

    @Test func healthMonitor() {
        let now = Date()
        var i = HealthMonitor.Input(jobRunning: true, lastProgressAt: now.addingTimeInterval(-30), stallCancelRequestedAt: nil,
                                    schedulableWork: false, workPendingSince: nil, canRun: true, watcherExpected: true, watcherRunning: true)
        #expect(HealthMonitor.evaluate(i, now: now).isEmpty, "a long copy that keeps progressing is not a stall")
        i.lastProgressAt = now.addingTimeInterval(-700)
        #expect(HealthMonitor.evaluate(i, now: now) == [.cancelStalledJob])
        i.stallCancelRequestedAt = now.addingTimeInterval(-200)
        #expect(HealthMonitor.evaluate(i, now: now) == [.abandonWorker])
        let idle = HealthMonitor.Input(jobRunning: false, lastProgressAt: nil, stallCancelRequestedAt: nil, schedulableWork: true,
                                       workPendingSince: now.addingTimeInterval(-120), canRun: true, watcherExpected: true, watcherRunning: false)
        #expect(HealthMonitor.evaluate(idle, now: now) == [.kickScheduler, .restartWatcher])
    }

    @Test func sourceValidation() throws {
        let s = try Sandbox()
        #expect((try? SourceValidator.validate(path: "/", existing: [], destinationDevice: nil).get()) == nil)
        #expect((try? SourceValidator.validate(path: "/System/Library", existing: [], destinationDevice: nil).get()) == nil)
        #expect((try? SourceValidator.validate(path: s.source, existing: [], destinationDevice: nil).get()) != nil)
        #expect((try? SourceValidator.validate(path: s.source + "/sub", existing: [], destinationDevice: nil).get()) == nil) // does not exist
        try FileManager.default.createDirectory(atPath: s.source + "/sub", withIntermediateDirectories: true)
        #expect((try? SourceValidator.validate(path: s.source + "/sub", existing: [s.folder], destinationDevice: nil).get()) == nil) // overlap
        #expect((try? SourceValidator.validate(path: s.base + "/src", existing: [s.folder], destinationDevice: nil).get()) == nil) // contains
        #expect((try? SourceValidator.validate(path: s.source, existing: [], destinationDevice: s.ctx.deviceID).get()) == nil) // same device
        #expect(SourceValidator.uniqueDestinationName(for: "/a/Fotos", taken: ["fotos", "Fotos (2)"]) == "Fotos (3)")
    }
}

@Suite("Armazenamento local")
struct StoreTests {
    @Test func issuesLifecycle() throws {
        let s = try Sandbox()
        let id = UUID()
        let f = SyncFailure(.transient, side: .destination, detail: "x")
        #expect(s.store.upsertIssue(folderID: id, relativePath: "a/b", failure: f).0 == .new)
        let (change, issue) = s.store.upsertIssue(folderID: id, relativePath: "a/b", failure: f)
        #expect(change == .repeated && issue.attempts == 2)
        #expect(s.store.upsertIssue(folderID: id, relativePath: "a/b", failure: SyncFailure(.busy, side: .source, detail: "")).0 == .changed)
        _ = s.store.upsertIssue(folderID: id, relativePath: "z/c", failure: f)
        let pruned = s.store.pruneIssues(folderID: id, scopes: [.init(path: "a", recursive: false)], keeping: [])
        #expect(pruned.map(\.relativePath) == ["a/b"])
        #expect(s.store.issues(folderID: id).map(\.relativePath) == ["z/c"])
        #expect(s.store.resolveIssue(folderID: id, relativePath: "z/c") != nil)
        #expect(s.store.issues().isEmpty)
    }

    @Test func activityFilterExportAndRetention() throws {
        let s = try Sandbox()
        let id = UUID()
        s.store.record(ActivityEntry(timestamp: Date().addingTimeInterval(-100 * 86400), kind: .copied, result: .completed, message: "velho"))
        s.store.record(ActivityEntry(kind: .copied, result: .completed, folderID: id, folderName: "docs", fileName: "Relatório \"final\".pdf", message: "Relatório.pdf foi copiado."))
        s.store.record(ActivityEntry(kind: .deleted, result: .completed, folderID: id, fileName: "x_y%.txt", message: "apagado"))
        s.store.flush()
        #expect(s.store.activities(ActivityFilter()).count == 3)
        #expect(s.store.activities(ActivityFilter(kinds: [.deleted])).count == 1)
        #expect(s.store.activities(ActivityFilter(fileQuery: "%")).count == 1, "LIKE wildcards are escaped")
        #expect(s.store.activities(ActivityFilter(folderID: id)).count == 2)
        let csv = s.store.export(ActivityFilter(), format: .csv)
        #expect(csv.contains("\"Relatório \"\"final\"\".pdf\""))
        #expect(s.store.applyRetention(activityDays: 90) == 1)
        #expect(s.store.activities(ActivityFilter()).count == 2)
    }

    @Test func configRoundTripAndCorruption() throws {
        let s = try Sandbox()
        let store = ConfigStore(directory: URL(fileURLWithPath: s.base + "/cfg"))
        var cfg = AppConfig()
        cfg.folders = [s.folder]
        try store.save(cfg)
        try store.save(cfg)
        #expect(store.load().0 == cfg)
        try "{ corrompido".write(to: store.url, atomically: true, encoding: .utf8)
        let (recovered, warning, restored) = store.load()
        #expect(recovered == cfg, "falls back to the backup")
        #expect(warning != nil)
        #expect(restored, "the caller is told the configuration came from the backup")
        let aside = try FileManager.default.contentsOfDirectory(atPath: s.base + "/cfg").filter { $0.hasPrefix("config.unreadable-") }
        #expect(aside.count == 1, "the damaged file is preserved for diagnosis")
        // The next save must not replace the good backup with the damaged file.
        try store.save(cfg)
        let bak = try Data(contentsOf: store.url.appendingPathExtension("bak"))
        #expect(String(decoding: bak, as: UTF8.self).contains("corrompido") == false)
        #expect(store.load().restored == false)
    }
}

@Suite("Alteração contínua (ChurnMonitor)")
struct ChurnMonitorTests {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private func at(_ s: TimeInterval) -> Date { t0.addingTimeInterval(s) }

    @Test("um pico curto, mesmo grande, não segura a pasta")
    func shortBurstIsNormal() {
        var m = ChurnMonitor()
        for s in stride(from: 0.0, to: 90, by: 1) { #expect(m.record(50, at: at(s)) == nil) }
        #expect(!m.isChurning)
        #expect(m.heldUntil(now: at(90)) == nil)
    }

    @Test("salvamentos ocasionais por muito tempo não seguram a pasta")
    func autosaveIsNormal() {
        var m = ChurnMonitor()
        for s in stride(from: 0.0, to: 3600, by: 30) { _ = m.record(1, at: at(s)) }
        #expect(!m.isChurning)
    }

    /// Starts a sustained stream (10 events every 5 s) until the folder is churning; returns when it started.
    private func churning(_ m: inout ChurnMonitor) throws -> Date {
        var started: Date?
        for s in stride(from: 0.0, to: 600, by: 5) where started == nil {
            if m.record(10, at: at(s)) == .started { started = at(s) }
        }
        let start = try #require(started)
        #expect(start.timeIntervalSince(t0) >= 300, "needs at least 6 active minutes")
        #expect(m.isChurning)
        return start
    }

    @Test("1.6.2: enquanto a pasta muda, nada roda; a cada 30 min ela é conferida e só é liberada se estiver parada")
    func sustainedStreamIsHeld() throws {
        var m = ChurnMonitor()
        let start = try churning(&m)
        #expect(m.nextCheck == start.addingTimeInterval(1800))
        // Changing every 5 s for 3 hours: never released, checked every 30 min, nothing in between.
        var now = start
        var checks = 0
        while now < start.addingTimeInterval(3 * 3600) {
            now = now.addingTimeInterval(5)
            _ = m.record(10, at: now)
            let t = m.refresh(now: now)
            #expect(t != .ended, "still changing: never released")
            if t == .postponed { checks += 1; #expect(m.nextCheck == now.addingTimeInterval(1800)) }
            let until = try #require(m.heldUntil(now: now))
            #expect(until > now && until <= now.addingTimeInterval(1800))
        }
        #expect(checks == 6, "one check every 30 min: \(checks)")
        #expect(m.isChurning)
    }

    @Test("1.6.2: parada logo depois de uma conferência, a pasta espera a próxima; parada há 5 min, é liberada")
    func releasedOnlyAtACheck() throws {
        var m = ChurnMonitor()
        let start = try churning(&m)
        let last = start.addingTimeInterval(60)
        _ = m.record(10, at: last)
        // Quiet from `last` on: 2 or 10 minutes of calm do not release it before the check.
        #expect(m.refresh(now: last.addingTimeInterval(120)) == nil)
        #expect(m.refresh(now: last.addingTimeInterval(600)) == nil)
        #expect(m.heldUntil(now: last.addingTimeInterval(600)) == start.addingTimeInterval(1800))
        // At the check, quiet for well over 5 min: released.
        #expect(m.refresh(now: start.addingTimeInterval(1800)) == .ended)
        #expect(!m.isChurning)
        #expect(m.heldUntil(now: start.addingTimeInterval(1800)) == nil)

        // Changed 4 min before the check: not stopped yet, postponed 30 min.
        var n = ChurnMonitor()
        let s2 = try churning(&n)
        _ = n.record(10, at: s2.addingTimeInterval(1800 - 240))
        #expect(n.refresh(now: s2.addingTimeInterval(1800)) == .postponed)
        #expect(n.refresh(now: s2.addingTimeInterval(1800 + 600)) == nil, "no release between checks")
        #expect(n.refresh(now: s2.addingTimeInterval(3600)) == .ended)
    }

    @Test("relógio voltando para trás encerra o estado em vez de segurar a pasta")
    func clockBackwards() {
        var m = ChurnMonitor(limits: .init(slot: 1, window: 10, minActiveSlots: 2, minEvents: 4, calm: 5, checkInterval: 60))
        _ = m.record(2, at: at(0)); #expect(m.record(2, at: at(1)) == .started)
        #expect(m.refresh(now: at(-100)) == .ended)
    }

    @Test("1.6.2: aviso de alteração contínua cita as pastas pelo nome e o intervalo em palavras")
    func changingWording() {
        #expect(MirrorService.changingMessage(["mamba"]).hasPrefix("A pasta mamba está sendo alterada sem parar"))
        #expect(MirrorService.changingMessage([]).hasPrefix("Uma pasta está"))
        #expect(MirrorService.changingMessage(["a", "b", "c"]).hasPrefix("As pastas a, b e c estão sendo alteradas"))
        #expect(MirrorService.duration(1800) == "30 minutos")
        #expect(MirrorService.duration(60) == "1 minuto")
        #expect(MirrorService.duration(10) == "10 segundos")
    }
}
