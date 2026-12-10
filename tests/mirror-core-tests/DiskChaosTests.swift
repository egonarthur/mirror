import Foundation
import CryptoKit
import os
import Testing
@testable import MirrorCore

private let diskTestsEnabled = ProcessInfo.processInfo.environment["MIRROR_DISK_TESTS"] != nil

/// Content view of a tree for comparisons: relative path → type + SHA-256 (or link target).
func treeHashes(_ root: String, skipping: Set<String> = []) -> [String: String] {
    var out: [String: String] = [:]
    let fm = FileManager.default
    guard let e = fm.enumerator(atPath: root) else { return out }
    while let rel = e.nextObject() as? String {
        if skipping.contains(where: { rel == $0 || rel.hasPrefix($0 + "/") }) { continue }
        let p = root + "/" + rel
        var st = stat()
        guard lstat(p, &st) == 0 else { continue }
        switch st.st_mode & S_IFMT {
        case S_IFREG: out[rel] = "f|" + SHA256.hash(data: fm.contents(atPath: p) ?? Data()).description
        case S_IFLNK: out[rel] = "l|" + ((try? fm.destinationOfSymbolicLink(atPath: p)) ?? "")
        case S_IFDIR: out[rel] = "d"
        default: out[rel] = "o"
        }
    }
    return out
}

private func diff(_ a: [String: String], _ b: [String: String]) -> [String] {
    Set(a.keys).union(b.keys).sorted().filter { a[$0] != b[$0] }.map { "\($0): src=\(a[$0] ?? "-") dst=\(b[$0] ?? "-")" }
}

@Suite("Homologação com imagens de disco: falhas, notificações perdidas e caos", .serialized, .enabled(if: diskTestsEnabled))
struct DiskChaosTests {
    @Test("A-03: montagem sem notificação e marcador ilegível se recuperam sozinhos", .timeLimit(.minutes(3)))
    func recoversWithoutNotifications() throws {
        let h = try ServiceHarness()
        let img = try DiskImage(fs: "APFS", name: "MirrorRC-\(Int.random(in: 1000...9999))", in: h.base)
        h.volumes.set([img.mountPath!])
        h.service.start()
        h.write("a.txt", "a")
        h.choose(img.mountPath!)
        _ = h.add(h.source)
        h.waitFor("synced") { $0.overall == .synced }

        // Disconnection seen by the system, but the reconnection notification is lost.
        let oldMount = img.mountPath!
        img.detach()
        h.volumes.set([])
        h.service.simulate(.volumeUnmounted(oldMount))
        h.waitFor("waiting") { $0.overall == .waitingDevice }
        h.write("enquanto-fora.txt", "f")
        try img.attach()
        h.volumes.set([img.mountPath!]) // no .volumeMounted event
        h.waitFor("ready again without any event", timeout: 30) { $0.overall == .synced && $0.device?.isConnected == true }
        #expect(FileManager.default.fileExists(atPath: img.mountPath! + "/Mirror/Trabalho/enquanto-fora.txt"))

        // The marker becomes unreadable (transient corruption): the device is not trusted…
        let markerPath = img.mountPath! + "/Mirror/.mirror/volume.json"
        let good = try Data(contentsOf: URL(fileURLWithPath: markerPath))
        try Data("{ corrompido".utf8).write(to: URL(fileURLWithPath: markerPath))
        h.write("gatilho.txt", "g", age: 5)
        let snap = h.waitFor("identity uncertain", timeout: 40) { $0.device?.problem == .identityUncertain }
        #expect(snap.overall == .critical)
        #expect(!FileManager.default.fileExists(atPath: img.mountPath! + "/Mirror/Trabalho/gatilho.txt"), "nothing written while identity is uncertain")
        // …and when it is readable again, the app resumes alone.
        try good.write(to: URL(fileURLWithPath: markerPath))
        h.waitFor("resumed alone", timeout: 30) { $0.overall == .synced && $0.device?.problem == nil }
        #expect(FileManager.default.fileExists(atPath: img.mountPath! + "/Mirror/Trabalho/gatilho.txt"))
        h.service.stop()
    }

    @Test("A-04: verificação de integridade com o dispositivo falhando não entra em laço", .timeLimit(.minutes(2)))
    func auditDoesNotLoop() throws {
        let h = try ServiceHarness()
        let img = try DiskImage(fs: "APFS", name: "MirrorAL-\(Int.random(in: 1000...9999))", in: h.base)
        h.volumes.set([img.mountPath!])
        h.service.start()
        for i in 0..<20 { h.write("f\(i).txt", "\(i)") }
        h.choose(img.mountPath!)
        _ = h.add(h.source)
        h.waitFor("synced") { $0.overall == .synced }
        try FileManager.default.removeItem(atPath: img.mountPath! + "/Mirror/.mirror/volume.json")
        h.service.runIntegrityAudit()
        h.waitFor("device problem", timeout: 40) { $0.device?.problem == .markerMissing }
        Thread.sleep(forTimeInterval: 6)
        h.service.store.flush()
        let starts = h.service.store.techEntries(limit: 5000).filter { $0.category == "integrity" && $0.message.hasPrefix("audit start") }.count
        #expect(starts <= 2, "audit restarted \(starts) times")
        #expect(FileManager.default.fileExists(atPath: img.mountPath! + "/Mirror/Trabalho/f0.txt"), "nothing deleted")
        h.service.stop()
    }

    @Test("A-12: volume montado dentro da pasta de origem não é espelhado", .timeLimit(.minutes(2)))
    func mountInsideSource() throws {
        let s = try Sandbox()
        s.write("a.txt", "a")
        let mp = s.source + "/Montado"
        try FileManager.default.createDirectory(atPath: mp, withIntermediateDirectories: true)
        let image = s.base + "/interno.dmg"
        try DiskImage.run(["create", "-size", "20m", "-fs", "APFS", "-volname", "MirrorInner", "-o", image, "-quiet"])
        try DiskImage.run(["attach", image, "-nobrowse", "-mountpoint", mp, "-quiet"])
        defer { _ = try? DiskImage.run(["detach", mp, "-force", "-quiet"]) }
        try "de outro volume".write(toFile: mp + "/outro.txt", atomically: true, encoding: .utf8)
        let o = s.sync()
        #expect(o.end == .completed)
        #expect(s.mirrorHas("a.txt"))
        #expect(!s.mirrorHas("Montado"), "another volume is never mirrored")
        _ = try DiskImage.run(["detach", mp, "-force", "-quiet"])
        #expect(s.sync().end == .completed)
        #expect(s.mirrorContent("a.txt") == "a")
    }

    @Test("Caos: duas pastas alteradas em paralelo, desconexões com e sem aviso, repouso, temporários órfãos",
          .timeLimit(.minutes(6)))
    func chaos() throws {
        let h = try ServiceHarness()
        let second = h.base + "/Origem/Pessoal"
        try FileManager.default.createDirectory(atPath: second, withIntermediateDirectories: true)
        let img = try DiskImage(fs: "APFS", name: "MirrorCH-\(Int.random(in: 1000...9999))", sizeMB: 400, in: h.base)
        h.volumes.set([img.mountPath!])
        h.service.start()
        let roots = [h.source, second]
        @Sendable func randomOps(_ root: String, _ rng: inout SeededRNG, count: Int) {
            let fm = FileManager.default
            for _ in 0..<count {
                let items = (fm.enumerator(atPath: root)?.allObjects as? [String] ?? []).sorted()
                let dirs = items.filter { var st = stat(); return lstat(root + "/" + $0, &st) == 0 && (st.st_mode & S_IFMT) == S_IFDIR }
                let files = items.filter { var st = stat(); return lstat(root + "/" + $0, &st) == 0 && (st.st_mode & S_IFMT) == S_IFREG }
                let dir = dirs.isEmpty || Bool.random(using: &rng) ? "" : dirs[Int.random(in: 0..<dirs.count, using: &rng)] + "/"
                switch Int.random(in: 0..<10, using: &rng) {
                case 0..<4:
                    let p = root + "/" + dir + "arq-\(Int.random(in: 0..<40, using: &rng)).txt"
                    try? Data((0..<Int.random(in: 1...5000, using: &rng)).map { _ in UInt8.random(in: 0...255, using: &rng) }).write(to: URL(fileURLWithPath: p))
                case 4..<6:
                    if !files.isEmpty { unlink(root + "/" + files[Int.random(in: 0..<files.count, using: &rng)]) }
                case 6:
                    try? fm.createDirectory(atPath: root + "/" + dir + "pasta-\(Int.random(in: 0..<8, using: &rng))", withIntermediateDirectories: true)
                case 7:
                    if !files.isEmpty { rename(root + "/" + files[Int.random(in: 0..<files.count, using: &rng)], root + "/" + dir + "movido-\(Int.random(in: 0..<20, using: &rng)).txt") }
                case 8:
                    if !dirs.isEmpty { rename(root + "/" + dirs[Int.random(in: 0..<dirs.count, using: &rng)], root + "/renomeada-\(Int.random(in: 0..<5, using: &rng))") }
                default:
                    if !dirs.isEmpty { try? fm.removeItem(atPath: root + "/" + dirs[Int.random(in: 0..<dirs.count, using: &rng)]) }
                }
            }
        }
        var rng = SeededRNG(seed: 4242)
        for r in roots { randomOps(r, &rng, count: 60) }
        h.choose(img.mountPath!)
        _ = h.add(h.source)
        _ = h.add(second)

        let running = OSAllocatedUnfairLock(initialState: true)
        let writers = roots.enumerated().map { i, root in
            Thread {
                var local = SeededRNG(seed: 777 + UInt64(i))
                while running.withLock({ $0 }) {
                    randomOps(root, &local, count: 3)
                    Thread.sleep(forTimeInterval: Double.random(in: 0.05...0.4, using: &local))
                }
            }
        }
        writers.forEach { $0.start() }

        var events = (disconnects: 0, silent: 0, sleeps: 0)
        for round in 0..<10 {
            Thread.sleep(forTimeInterval: Double.random(in: 1...3, using: &rng))
            switch round % 3 {
            case 0, 1: // disconnect, announced or not, then reconnect
                let announced = Bool.random(using: &rng)
                let oldMount = img.mountPath!
                img.detach()
                h.volumes.set([])
                if announced { h.service.simulate(.volumeUnmounted(oldMount)) } else { events.silent += 1 }
                events.disconnects += 1
                Thread.sleep(forTimeInterval: Double.random(in: 0.5...3, using: &rng))
                try img.attach()
                // Leftover of an interrupted transfer.
                FileManager.default.createFile(atPath: img.mountPath! + "/Mirror/.mirror/tmp/\(UUID().uuidString).partial", contents: Data(count: 100))
                h.volumes.set([img.mountPath!])
                if Bool.random(using: &rng) { h.service.simulate(.volumeMounted(img.mountPath!)) }
            default: // sleep and wake
                events.sleeps += 1
                h.service.simulate(.willSleep)
                Thread.sleep(forTimeInterval: Double.random(in: 0.2...1.5, using: &rng))
                h.service.simulate(.didWake)
            }
        }
        running.withLock { $0 = false }
        Thread.sleep(forTimeInterval: 0.6)
        // Conditions restored: every file old enough to be stable, one explicit reconciliation.
        for r in roots {
            for rel in (FileManager.default.enumerator(atPath: r)?.allObjects as? [String] ?? []) {
                let t = Date().addingTimeInterval(-60).timeIntervalSince1970
                var times = [timespec(tv_sec: Int(t), tv_nsec: 0), timespec(tv_sec: Int(t), tv_nsec: 0)]
                utimensat(AT_FDCWD, r + "/" + rel, &times, AT_SYMLINK_NOFOLLOW)
            }
        }
        h.service.syncNow()
        let snap = h.waitFor("converged", timeout: 120) { s in
            (s.overall == .synced && s.issues.isEmpty && s.device?.isConnected == true) || s.folders.contains { $0.heldDeletion != nil }
        }
        // Mass deletions may legitimately be held by the barrier during chaos: confirm and converge.
        if snap.folders.contains(where: { $0.heldDeletion != nil }) {
            for f in snap.folders where f.heldDeletion != nil { h.service.confirmDeletions(f.id) }
            h.waitFor("converged after confirmation", timeout: 60) { $0.overall == .synced && $0.issues.isEmpty }
        }
        let mirrorRoot = img.mountPath! + "/Mirror"
        for (root, name) in [(h.source, "Trabalho"), (second, "Pessoal")] {
            let d = diff(treeHashes(root), treeHashes(mirrorRoot + "/" + name))
            #expect(d.isEmpty, "\(name) differs after chaos: \(d.prefix(10))")
        }
        let leftovers = (try? FileManager.default.contentsOfDirectory(atPath: mirrorRoot + "/.mirror/tmp")) ?? []
        #expect(leftovers.isEmpty, "temporary files left: \(leftovers)")
        print("CHAOS disconnects=\(events.disconnects) silent=\(events.silent) sleeps=\(events.sleeps)")
        h.service.stop()
    }
}
