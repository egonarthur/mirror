import Foundation
import CryptoKit
import os
import Testing
@testable import MirrorCore

/// Deterministic pseudo-random generator (SplitMix64): a failing seed can be replayed exactly.
struct SeededRNG: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// Random sequences of source operations, faults, interruptions, lost/duplicated/reordered events and
/// tampering with the mirror. After every job: the source is untouched, no file in the mirror is ever a
/// partial or foreign content, and unreadable areas keep their copies. At the end, with conditions
/// restored, the mirror must equal the source byte for byte (SHA-256).
final class AdversarialSimulation {
    let s: Sandbox
    var rng: SeededRNG
    let seed: UInt64
    let caseSensitive: Bool
    /// Every content ever written at a path (key normalised like the destination compares names).
    var history: [String: Set<String>] = [:]
    var linkHistory: [String: Set<String>] = [:]
    var touchedDirs = Set<String>()
    /// Contents written directly into the mirror (external changes), by hash → path where written.
    var tampered: [String: String] = [:]
    var log: [String] = []
    var auditRepairs = 0
    var stats = (ops: 0, jobs: 0, faults: 0, cancels: 0, tampering: 0, unreadable: 0, busy: 0)
    static let fixedBigMtime: TimeInterval = 1_700_000_000 // all big files share it: worst case for move detection

    init(seed: UInt64) throws {
        self.seed = seed
        rng = SeededRNG(seed: seed)
        s = try Sandbox()
        s.folder.exclusions = ["*.tmp", "cache/"]
        caseSensitive = s.ctx.caps.caseSensitive
    }

    deinit { FaultInjection.unregister(root: s.ctx.rootPath) }

    func key(_ rel: String) -> String { NameFolding.key(rel, caseSensitive: caseSensitive) }

    // MARK: Random helpers

    func chance(_ p: Double) -> Bool { Double.random(in: 0..<1, using: &rng) < p }
    func pick<T>(_ a: [T]) -> T? { a.isEmpty ? nil : a[Int.random(in: 0..<a.count, using: &rng)] }

    static let names = ["a.txt", "B.txt", "notas.md", "relatório.pdf", "cafe\u{301}.txt", "dados 1.csv", "x.tmp", "日本.txt",
                        ".oculto", "foto.jpg", "c", "Leia-me"]
    static let dirNames = ["docs", "Fotos", "cache", "sub", "Projetos 2026", "ação", "z"]

    func sourceItems() -> (files: [String], dirs: [String], links: [String]) {
        var files: [String] = [], dirs: [String] = [], links: [String] = []
        let fm = FileManager.default
        guard let e = fm.enumerator(atPath: s.source) else { return ([], [], []) }
        while let rel = e.nextObject() as? String {
            var st = stat()
            guard lstat(s.source + "/" + rel, &st) == 0 else { continue }
            switch st.st_mode & S_IFMT {
            case S_IFREG: files.append(rel)
            case S_IFDIR: dirs.append(rel)
            case S_IFLNK: links.append(rel)
            default: break
            }
        }
        return (files.sorted(), dirs.sorted(), links.sorted())
    }

    func randomDir(_ dirs: [String]) -> String { chance(0.3) ? "" : (pick(dirs) ?? "") }

    func bytes(_ count: Int) -> Data {
        var d = Data(count: count)
        for i in 0..<count { d[i] = UInt8.random(in: 0...255, using: &rng) }
        return d
    }

    func record(_ rel: String, _ data: Data) {
        history[key(rel), default: []].insert(SHA256.hash(data: data).description)
    }

    func touch(_ rel: String) { touchedDirs.insert(RelPath.parent(rel)) }

    func writeFile(_ rel: String, big: Bool = false) {
        let path = s.source + "/" + rel
        try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        var st = stat()
        if lstat(path, &st) == 0, (st.st_mode & S_IFMT) != S_IFREG { return }
        let data: Data
        if big {
            // Same size and date for every big file; only the first bytes differ.
            var d = Data(count: 8 << 20 + 4096)
            let tag = bytes(64)
            d.replaceSubrange(0..<64, with: tag)
            data = d
        } else {
            data = bytes(Int.random(in: 0...3000, using: &rng))
        }
        guard (try? data.write(to: URL(fileURLWithPath: path))) != nil else { return }
        record(rel, data)
        if big {
            var times = [timespec(tv_sec: Int(Self.fixedBigMtime), tv_nsec: 0), timespec(tv_sec: Int(Self.fixedBigMtime), tv_nsec: 0)]
            utimensat(AT_FDCWD, path, &times, AT_SYMLINK_NOFOLLOW)
        } else if chance(0.15) {
            stats.busy += 1 // left "being written": recent date
        } else {
            s.setAge(rel, Double.random(in: 10...100_000, using: &rng))
        }
        touch(rel)
    }

    /// Records the content of every file below `rel` under its new path (moves and renames).
    func rehome(from: String, to: String) {
        // Earlier versions travel with the item: the mirror may still hold an older version of the same
        // file when it renames the directory, which is outdated but legitimate content (updated next).
        let kf = key(from), kt = key(to)
        for (k, v) in history where k == kf || k.hasPrefix(kf + "/") {
            history[kt + k.dropFirst(kf.count), default: []].formUnion(v)
        }
        for (k, v) in linkHistory where k == kf || k.hasPrefix(kf + "/") {
            linkHistory[kt + k.dropFirst(kf.count), default: []].formUnion(v)
        }
        let fm = FileManager.default
        let path = s.source + "/" + to
        var st = stat()
        guard lstat(path, &st) == 0 else { return }
        if (st.st_mode & S_IFMT) == S_IFREG, let d = fm.contents(atPath: path) { record(to, d); return }
        if (st.st_mode & S_IFMT) == S_IFLNK { linkHistory[key(to), default: []].insert((try? fm.destinationOfSymbolicLink(atPath: path)) ?? ""); return }
        guard let e = fm.enumerator(atPath: path) else { return }
        while let sub = e.nextObject() as? String {
            let p = path + "/" + sub
            if lstat(p, &st) == 0 {
                if (st.st_mode & S_IFMT) == S_IFREG, let d = fm.contents(atPath: p) { record(to + "/" + sub, d) }
                if (st.st_mode & S_IFMT) == S_IFLNK { linkHistory[key(to + "/" + sub), default: []].insert((try? fm.destinationOfSymbolicLink(atPath: p)) ?? "") }
            }
        }
    }

    // MARK: Source operations

    func randomOperation() {
        let (files, dirs, links) = sourceItems()
        stats.ops += 1
        switch Int.random(in: 0..<100, using: &rng) {
        case 0..<22: // create
            let rel = RelPath.join(randomDir(dirs), pick(Self.names)!)
            writeFile(rel)
        case 22..<35: // modify
            if let f = pick(files) { writeFile(f) }
        case 35..<45: // delete file or link
            if let f = pick(files + links) { unlink(s.source + "/" + f); touch(f) }
        case 45..<50: // delete directory
            if let d = pick(dirs) { try? FileManager.default.removeItem(atPath: s.source + "/" + d); touch(d) }
        case 50..<58: // rename/move a file
            if let f = pick(files) {
                let to = RelPath.join(randomDir(dirs), pick(Self.names)!)
                var st = stat()
                if lstat(s.source + "/" + to, &st) != 0 || (st.st_mode & S_IFMT) == S_IFREG {
                    if Foundation.rename(s.source + "/" + f, s.source + "/" + to) == 0 { rehome(from: f, to: to); touch(f); touch(to) }
                }
            }
        case 58..<64: // rename/move a directory
            if let d = pick(dirs) {
                let parent = randomDir(dirs)
                let to = RelPath.join(parent, pick(Self.dirNames)! + (chance(0.5) ? "" : " \(Int.random(in: 1...9, using: &rng))"))
                if to != d, !to.hasPrefix(d + "/"), !FileManager.default.fileExists(atPath: s.source + "/" + to) {
                    if Foundation.rename(s.source + "/" + d, s.source + "/" + to) == 0 { rehome(from: d, to: to); touch(d); touch(to) }
                }
            }
        case 64..<70: // case-only rename
            if let f = pick(files) {
                let name = RelPath.name(f)
                let flipped = name == name.lowercased() ? name.uppercased() : name.lowercased()
                let to = RelPath.join(RelPath.parent(f), flipped)
                if to != f, Foundation.rename(s.source + "/" + f, s.source + "/" + to) == 0 { rehome(from: f, to: to); touch(f) }
            }
        case 70..<78: // new directory with files
            let d = RelPath.join(randomDir(dirs), pick(Self.dirNames)!)
            for _ in 0..<Int.random(in: 1...4, using: &rng) { writeFile(RelPath.join(d, pick(Self.names)!)) }
        case 78..<82: // symbolic link
            let rel = RelPath.join(randomDir(dirs), "atalho-\(Int.random(in: 1...5, using: &rng))")
            let target = pick(["../a.txt", "/nao/existe", "docs", "relatório.pdf"])!
            unlink(s.source + "/" + rel)
            if symlink(target, s.source + "/" + rel) == 0 { linkHistory[key(rel), default: []].insert(target); touch(rel) }
        case 82..<85: // type change: file <-> directory
            if let f = pick(files) {
                unlink(s.source + "/" + f)
                writeFile(f + "/dentro.txt") // file becomes a directory with the same name
            } else if let d = pick(dirs) {
                try? FileManager.default.removeItem(atPath: s.source + "/" + d)
                writeFile(d)
            }
        case 85..<88: // big file (move detection with identical size and date)
            let bigCount = files.filter { (try? FileManager.default.attributesOfItem(atPath: s.source + "/" + $0)[.size] as? Int) ?? 0 > 8 << 20 }.count
            if bigCount < 3 { writeFile(RelPath.join(randomDir(dirs), "grande-\(Int.random(in: 1...4, using: &rng)).bin"), big: true) }
        case 88..<94: // permission-only change
            if let f = pick(files) { chmod(s.source + "/" + f, chance(0.5) ? 0o600 : 0o644); touch(f) }
        default: // excluded content
            writeFile(RelPath.join(randomDir(dirs), "cache/lixo-\(Int.random(in: 1...3, using: &rng)).bin"))
        }
    }

    // MARK: Tampering with the mirror (external changes)

    func tamperMirror() {
        stats.tampering += 1
        let fm = FileManager.default
        var mirrorFiles: [String] = []
        if let e = fm.enumerator(atPath: s.mirror) {
            while let rel = e.nextObject() as? String {
                var st = stat()
                if lstat(s.mirror + "/" + rel, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG { mirrorFiles.append(rel) }
            }
        }
        switch Int.random(in: 0..<4, using: &rng) {
        case 0: // content changed by hand (date changes too)
            if let f = pick(mirrorFiles.sorted()) {
                let d = bytes(100)
                if (try? d.write(to: URL(fileURLWithPath: s.mirror + "/" + f))) != nil { record(f, d); tampered[SHA256.hash(data: d).description] = f }
            }
        case 1: // deleted by hand
            if let f = pick(mirrorFiles.sorted()) { unlink(s.mirror + "/" + f) }
        case 2: // foreign file added
            let d = bytes(50)
            let rel = "estranho-\(Int.random(in: 1...3, using: &rng)).dat"
            if (try? d.write(to: URL(fileURLWithPath: s.mirror + "/" + rel))) != nil { record(rel, d) }
        default: // leftover of an interrupted transfer
            fm.createFile(atPath: s.ctx.temporaryDirectory + "/\(UUID().uuidString).partial", contents: bytes(30))
        }
    }

    // MARK: Jobs

    func mirrorFingerprint(under rel: String) -> [String: String] {
        Sandbox.fingerprint(rel.isEmpty ? s.mirror : s.mirror + "/" + rel)
    }

    func runJob() {
        stats.jobs += 1
        let sourceBefore = Sandbox.fingerprint(s.source)

        // Scopes: full, or what events would have said — some lost, duplicated, reordered, irrelevant.
        var scopes: [SyncScope]
        if chance(0.3) {
            scopes = [.full]
        } else {
            scopes = touchedDirs.filter { _ in !chance(0.2) }.map { SyncScope(path: $0, recursive: chance(0.3)) }
            if chance(0.3), let extra = pick(Array(touchedDirs)) { scopes.append(SyncScope(path: extra, recursive: false)) }
            if chance(0.2) { scopes.append(SyncScope(path: "nao/existe", recursive: true)) }
            scopes.shuffle(using: &rng)
            if scopes.isEmpty { scopes = [SyncScope(path: "", recursive: false)] }
        }

        // An unreadable directory on the source: its mirror copy must not change at all.
        var locked: String?
        if chance(0.15), let d = pick(sourceItems().dirs.filter { !$0.contains("cache") }) {
            locked = d
            chmod(s.source + "/" + d, 0o000)
            stats.unreadable += 1
        }
        let lockedMirrorBefore = locked.map { mirrorFingerprint(under: $0) }

        // Faults and interruptions.
        let token = CancellationToken()
        let faultRate = chance(0.4) ? Double.random(in: 0.02...0.3, using: &rng) : 0
        let cancelAfter = chance(0.2) ? Int.random(in: 1...40, using: &rng) : Int.max
        let counter = OSAllocatedUnfairLock(initialState: 0)
        let faultSeed = rng.next()
        let rngLock = OSAllocatedUnfairLock(initialState: SeededRNG(seed: faultSeed))
        let statsLock = OSAllocatedUnfairLock(initialState: (faults: 0, cancels: 0))
        FaultInjection.register(root: s.ctx.rootPath) { point, path in
            let n = counter.withLock { $0 += 1; return $0 }
            if n == cancelAfter { token.cancel(.deviceRemoving); statsLock.withLock { $0.cancels += 1 } }
            let roll = rngLock.withLock { Double.random(in: 0..<1, using: &$0) }
            guard roll < faultRate else { return nil }
            statsLock.withLock { $0.faults += 1 }
            switch point {
            case .copyData: return SyncFailure(.ioError, side: .destination, errno: EIO, detail: "injected read/write error")
            case .durability: return SyncFailure(.ioError, side: .destination, errno: EIO, detail: "injected flush error")
            case .install, .move: return SyncFailure(.transient, side: .destination, errno: EBUSY, detail: "injected busy")
            case .remove: return SyncFailure(.transient, side: .destination, errno: EACCES, detail: "injected locked")
            case .makeDirectory: return SyncFailure(.transient, side: .destination, errno: EAGAIN, detail: "injected")
            }
        }
        let outcome = s.sync(scopes, cancel: token)
        FaultInjection.unregister(root: s.ctx.rootPath)
        let st = statsLock.withLock { $0 }
        stats.faults += st.faults
        stats.cancels += st.cancels
        if let locked { chmod(s.source + "/" + locked, 0o755) }
        log.append("job \(stats.jobs): scopes=\(scopes.count) fault=\(String(format: "%.2f", faultRate)) cancel=\(cancelAfter) locked=\(locked ?? "-") -> \(outcome.end) changes=\(outcome.changes) failures=\(outcome.failures)")
        if case .completed = outcome.end, faultRate == 0, locked == nil { touchedDirs.removeAll() }

        // Invariant 1: the source is never modified by a job.
        let sourceAfter = Sandbox.fingerprint(s.source)
        #expect(sourceAfter == sourceBefore, "seed \(seed): source modified by job \(stats.jobs)")
        // Invariant 2: every mirrored file holds a complete content that existed at that path.
        checkNoForeignContent()
        // Invariant 3: an unreadable area keeps its copies exactly.
        // Exception: when an ancestor folder was renamed, the engine renames its mirror copy, so the old
        // copies of the unreadable folder arrive at the new path (moved, never read or deleted). Then the
        // copies that were already there must still be identical, and checkNoForeignContent() proves the
        // arrivals are contents that existed at those paths.
        if let locked, let before = lockedMirrorBefore {
            let after = mirrorFingerprint(under: locked)
            let context = "\n" + log.suffix(4).joined(separator: "\n")
            if outcome.renamed > 0 {
                for (rel, fp) in before {
                    #expect(after[rel] == fp, "seed \(seed): copy \(locked)/\(rel) under an unreadable folder changed in job \(stats.jobs)\(context)")
                }
            } else {
                #expect(after == before, "seed \(seed): mirror under unreadable \(locked) changed in job \(stats.jobs)\(context)")
            }
        }
    }

    func checkNoForeignContent() {
        let fm = FileManager.default
        guard let e = fm.enumerator(atPath: s.mirror) else { return }
        while let rel = e.nextObject() as? String {
            let p = s.mirror + "/" + rel
            var st = stat()
            guard lstat(p, &st) == 0 else { continue }
            #expect(!rel.hasSuffix(".partial"), "seed \(seed): temporary file outside the internal folder: \(rel)")
            if (st.st_mode & S_IFMT) == S_IFREG {
                let h = SHA256.hash(data: fm.contents(atPath: p) ?? Data()).description
                if history[key(rel)]?.contains(h) != true {
                    let elsewhere = history.filter { $0.value.contains(h) }.map(\.key)
                    let origin = tampered[h].map { "tampered at \($0)" } ?? (elsewhere.isEmpty ? "never written anywhere" : "written at \(elsewhere)")
                    Issue.record("seed \(seed): \(rel) in the mirror has content never written at that path (job \(stats.jobs)); content was \(origin)\n\(log.suffix(4).joined(separator: "\n"))")
                }
            } else if (st.st_mode & S_IFMT) == S_IFLNK {
                let target = (try? fm.destinationOfSymbolicLink(atPath: p)) ?? ""
                #expect(linkHistory[key(rel)]?.contains(target) == true, "seed \(seed): link \(rel) has unknown target")
            }
        }
    }

    /// Restores normal conditions and reconciles until stable; returns the number of passes.
    func settleAndVerify() -> Int {
        FaultInjection.unregister(root: s.ctx.rootPath)
        let (files, _, _) = sourceItems()
        // Everything becomes stable, except big files, which keep their shared date (move-detection worst case).
        for f in files {
            var st = stat()
            if lstat(s.source + "/" + f, &st) == 0, st.st_size < 8 << 20 { s.setAge(f, 120) }
        }
        _ = DestinationOps.cleanTemporaryFiles(s.ctx)
        var passes = 0
        for _ in 0..<5 {
            passes += 1
            let o = s.sync([.full], approved: .max)
            log.append("settle \(passes): \(o.end) copied=\(o.copied) updated=\(o.updated) deleted=\(o.deleted) moved=\(o.moved) renamed=\(o.renamed) dirs=\(o.dirsCreated) meta=\(o.metadataFixed) failures=\(o.failures) issues=\(s.store.issues(folderID: s.folder.id).map { "\($0.relativePath):\($0.kind)" }.prefix(5))")
            #expect(o.end == .completed, "seed \(seed): final pass \(passes) ended \(o.end)")
            if o.changes == 0 && o.failures == 0 && o.metadataFixed == 0 { break }
        }
        // Excluded items exist only on the source.
        var excluded = Set<String>()
        let matcher = ExclusionMatcher(s.folder.exclusions)
        if let e = FileManager.default.enumerator(atPath: s.source) {
            while let rel = e.nextObject() as? String {
                var st = stat()
                lstat(s.source + "/" + rel, &st)
                if matcher.isExcluded(relativePath: rel, name: RelPath.name(rel), isDirectory: (st.st_mode & S_IFMT) == S_IFDIR) { excluded.insert(rel) }
            }
        }
        // Size + date comparison cannot see a content change that kept both (this simulation rewrites big
        // files keeping size and date on purpose). Only the content audit can: it must find and repair them.
        let metadataDiffs = s.treesMatch(excluding: excluded)
        let audit = IntegrityAuditor(folder: s.folder, ctx: s.ctx, store: s.store, progress: s.progress, cancel: CancellationToken()).run()
        auditRepairs = audit.repaired
        #expect(audit.finished && audit.notVerified == 0 && audit.mismatches.count == audit.repaired,
                "seed \(seed): audit \(audit.mismatches) repaired \(audit.repaired) notVerified \(audit.notVerified)")
        if audit.repaired > 0 {
            #expect(metadataDiffs.allSatisfy { $0.contains(".bin") || $0.contains(".BIN") }, "seed \(seed): only same-size-same-date rewrites may need the audit")
        }
        let diffs = s.treesMatch(excluding: excluded)
        #expect(diffs.isEmpty, "seed \(seed): mirror differs from source after settling: \(diffs.prefix(10))\n\(log.suffix(8).joined(separator: "\n"))")
        #expect(s.store.issues(folderID: s.folder.id).isEmpty, "seed \(seed): issues left: \(s.store.issues(folderID: s.folder.id).map { "\($0.relativePath):\($0.kind)" })")
        let leftovers = (try? FileManager.default.contentsOfDirectory(atPath: s.ctx.temporaryDirectory)) ?? []
        #expect(leftovers.isEmpty, "seed \(seed): temporary files left: \(leftovers)")
        return passes
    }

    func run(rounds: Int) -> Int {
        // Initial content and first copy.
        for _ in 0..<25 { randomOperation() }
        _ = s.sync()
        for _ in 0..<rounds {
            for _ in 0..<Int.random(in: 1...12, using: &rng) { randomOperation() }
            if chance(0.1) { tamperMirror() }
            runJob()
        }
        return settleAndVerify()
    }
}

@Suite("Simulação adversarial do motor (sequências aleatórias com falhas)", .serialized)
struct AdversarialSimulationTests {
    static let seeds: [UInt64] = {
        if let s = ProcessInfo.processInfo.environment["MIRROR_SIM_SEED"], let v = UInt64(s) { return [v] }
        if let s = ProcessInfo.processInfo.environment["MIRROR_SIM_SEEDS"], let n = UInt64(s) { return Array(100...(99 + n)) }
        return [1, 2, 3, 20261209, 0xC0FFEE]
    }()
    static let rounds = Int(ProcessInfo.processInfo.environment["MIRROR_SIM_ROUNDS"] ?? "") ?? 80

    @Test("Milhares de operações aleatórias: origem intacta, nunca conteúdo parcial, convergência por SHA-256",
          arguments: seeds)
    func randomSequences(seed: UInt64) throws {
        let sim = try AdversarialSimulation(seed: seed)
        let passes = sim.run(rounds: Self.rounds)
        print("SIM seed=\(seed) ops=\(sim.stats.ops) jobs=\(sim.stats.jobs) faults=\(sim.stats.faults) cancels=\(sim.stats.cancels) unreadable=\(sim.stats.unreadable) busy=\(sim.stats.busy) tampering=\(sim.stats.tampering) settlePasses=\(passes) auditRepairs=\(sim.auditRepairs)")
        #expect(passes <= 3, "seed \(seed): needed \(passes) passes to converge\n\(sim.log.suffix(6).joined(separator: "\n"))")
    }
}
