import Foundation
import Testing
@testable import MirrorCore

/// A temporary disk image mounted under /Volumes (hidden from Finder). Never a real device.
final class DiskImage {
    let imagePath: String
    let volumeName: String
    private(set) var mountPath: String?

    init(fs: String, name: String, sizeMB: Int = 200, in dir: String) throws {
        volumeName = name
        imagePath = dir + "/" + UUID().uuidString + ".dmg"
        try Self.run(["create", "-size", "\(sizeMB)m", "-fs", fs, "-volname", name, "-o", imagePath, "-quiet"])
        try attach()
    }

    /// `mountPoint`: attach somewhere else than /Volumes/<name> (a different mount path for the same device).
    func attach(at mountPoint: String? = nil) throws {
        let out = try Self.run(["attach", imagePath, "-nobrowse", "-plist"] + (mountPoint.map { ["-mountpoint", $0] } ?? []))
        guard let plist = try PropertyListSerialization.propertyList(from: out, format: nil) as? [String: Any],
              let entities = plist["system-entities"] as? [[String: Any]],
              let mp = entities.compactMap({ $0["mount-point"] as? String }).first else {
            throw NSError(domain: "DiskImage", code: 1, userInfo: [NSLocalizedDescriptionKey: "no mount point"])
        }
        mountPath = mp
    }

    func detach() {
        guard let mp = mountPath else { return }
        _ = try? Self.run(["detach", mp, "-force", "-quiet"])
        mountPath = nil
    }

    deinit {
        detach()
        try? FileManager.default.removeItem(atPath: imagePath)
    }

    @discardableResult
    static func run(_ args: [String]) throws -> Data {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        try p.run()
        try? pipe.fileHandleForWriting.close() // the child has its own copy; keeping ours leaks a descriptor
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        try? pipe.fileHandleForReading.close()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else {
            throw NSError(domain: "hdiutil", code: Int(p.terminationStatus), userInfo: [NSLocalizedDescriptionKey: args.joined(separator: " ")])
        }
        return data
    }
}

/// Thread-safe list of "connected" volumes handed to the service.
final class VolumeList: @unchecked Sendable {
    private let lock = NSLock()
    private var paths: [String] = []
    private var hangGate: DispatchSemaphore?
    private(set) var calls = 0
    func set(_ p: [String]) { lock.lock(); paths = p; lock.unlock() }
    /// Simulates a disk stuck in the system: every enumeration blocks until `release()`.
    func hang() { lock.lock(); hangGate = DispatchSemaphore(value: 0); lock.unlock() }
    func release() {
        lock.lock(); let g = hangGate; hangGate = nil; lock.unlock()
        g?.signal()
    }
    func volumes() -> [VolumeInfo] {
        lock.lock(); calls += 1; let g = hangGate; lock.unlock()
        if let g { g.wait(); g.signal() } // pass the release on to any other waiter
        lock.lock(); defer { lock.unlock() }
        return paths.compactMap { VolumeInspector.inspect(path: $0) }
    }
}

final class ServiceHarness {
    let base: String
    let source: String
    private(set) var service: MirrorService
    let volumes = VolumeList()
    let suite: String
    let env: MirrorService.Environment

    init(healthInterval: TimeInterval = 2, deviceTimeout: TimeInterval = 30, limits: HealthMonitor.Limits = .standard,
         debounce: TimeInterval = 0.5, maxDebounce: TimeInterval = 2, approveUnmounts: Bool = false,
         churn: ChurnMonitor.Limits = .standard) throws {
        base = DestinationGuard.realPath(NSTemporaryDirectory())! + "/mirror-it-" + UUID().uuidString
        source = base + "/Origem/Trabalho"
        try FileManager.default.createDirectory(atPath: source, withIntermediateDirectories: true)
        // An absolute path as suite name keeps the preferences file inside the test's own temporary directory:
        // nothing is ever written to ~/Library/Preferences (a named suite left files there, rewritten by cfprefsd).
        try FileManager.default.createDirectory(atPath: base + "/prefs", withIntermediateDirectories: true)
        suite = base + "/prefs/mirror-test-preferences"
        let prefs = Preferences(defaults: UserDefaults(suiteName: suite)!)
        prefs.weeklyAudit = false
        let vl = volumes
        var e = MirrorService.Environment(supportDirectory: URL(fileURLWithPath: base + "/support"), preferences: prefs,
                                        observeSystemEvents: false, watchFiles: true, volumes: { vl.volumes() },
                                        debounce: debounce, maxDebounce: maxDebounce, healthInterval: healthInterval,
                                        deviceTimeout: deviceTimeout, healthLimits: limits, approveUnmounts: approveUnmounts)
        e.churnLimits = churn
        env = e
        service = try MirrorService(environment: env)
    }

    /// Stops the service and starts a new one on the same support directory (an app relaunch).
    func relaunch() throws {
        service.stop()
        service = try MirrorService(environment: env)
        service.start()
    }

    deinit {
        service.stop()
        UserDefaults(suiteName: suite)?.synchronize() // nothing left for cfprefsd to write after the removal below
        try? FileManager.default.removeItem(atPath: base)
    }

    func write(_ rel: String, _ content: String, age: TimeInterval = 30) {
        let path = source + "/" + rel
        try! FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try! content.write(toFile: path, atomically: false, encoding: .utf8)
        let t = Date().addingTimeInterval(-age).timeIntervalSince1970
        var times = [timespec(tv_sec: Int(t), tv_nsec: 0), timespec(tv_sec: Int(t), tv_nsec: 0)]
        utimensat(AT_FDCWD, path, &times, 0)
    }

    @discardableResult
    func waitFor(_ what: String, timeout: TimeInterval = 30, _ condition: (StatusSnapshot) -> Bool) -> StatusSnapshot {
        let deadline = Date().addingTimeInterval(timeout)
        var snap = service.currentSnapshot()
        while Date() < deadline {
            snap = service.currentSnapshot()
            if condition(snap) { return snap }
            Thread.sleep(forTimeInterval: 0.1)
        }
        Issue.record("timeout waiting for \(what); status=\(snap.overall) \(snap.message) folders=\(snap.folders.map { "\($0.name):\($0.status)" }) issues=\(snap.issues.map { "\($0.relativePath):\($0.kind)" })")
        return snap
    }

    func waitForFile(_ path: String, exists: Bool = true, timeout: TimeInterval = 20) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if FileManager.default.fileExists(atPath: path) == exists { return true }
            Thread.sleep(forTimeInterval: 0.1)
        }
        return false
    }

    func choose(_ path: String) {
        let sem = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var err: String?
        service.chooseDestination(VolumeInspector.inspect(path: path)!) { e in err = e; sem.signal() }
        sem.wait()
        #expect(err == nil)
    }

    func add(_ path: String) -> [AddFolderResult] {
        let sem = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var res: [AddFolderResult] = []
        service.addFolders([path]) { r in res = r; sem.signal() }
        sem.wait()
        return res
    }
}

private let diskTestsEnabled = ProcessInfo.processInfo.environment["MIRROR_DISK_TESTS"] != nil

@Suite("Integração com imagens de disco (hdiutil)", .serialized, .enabled(if: diskTestsEnabled))
struct DiskImageIntegrationTests {
    @Test("APFS: uma leitura parcial preserva a contagem até o Mac voltar a permitir acesso", .timeLimit(.minutes(2)))
    func incompleteInventory() throws {
        let h = try ServiceHarness()
        let img = try DiskImage(fs: "APFS", name: "MirrorScan-\(Int.random(in: 1000...9999))", in: h.base)
        let mount = try #require(img.mountPath)
        defer { img.detach() }
        h.volumes.set([mount])
        h.write("aberta", "a")
        h.write("privada/arquivo", "b")
        h.service.start()
        h.choose(mount)
        #expect(h.add(h.source) == [.added(name: "Trabalho")])
        h.waitFor("inventário inicial") { $0.overall == .synced && $0.folders.first?.fileCount == 2 }

        let dir = h.source + "/privada"
        let copy = mount + "/Mirror/Trabalho/privada/arquivo"
        try #require(chmod(dir, 0) == 0)
        defer { chmod(dir, 0o755) }
        h.service.syncNow()
        let partial = h.waitFor("falha de leitura") { $0.overall == .attention && $0.issues.contains { $0.kind == .sourcePermission } }
        #expect(partial.folders.first?.fileCount == 2)
        #expect(FileManager.default.fileExists(atPath: copy))

        try #require(chmod(dir, 0o755) == 0)
        try FileManager.default.removeItem(atPath: dir + "/arquivo")
        h.service.syncNow()
        h.waitFor("exclusão observada no Mac") { $0.overall == .synced && $0.folders.first?.fileCount == 1 }
        #expect(!FileManager.default.fileExists(atPath: copy))
    }

    @Test("APFS: fluxo completo, tempo real, desconexão, reconexão e impostor com o mesmo nome", .timeLimit(.minutes(3)))
    func apfsLifecycle() throws {
        let h = try ServiceHarness()
        let volName = "MirrorIT-\(Int.random(in: 1000...9999))"
        let img = try DiskImage(fs: "APFS", name: volName, in: h.base)
        let mp = img.mountPath!
        h.volumes.set([mp])
        h.service.start()

        for i in 0..<30 { h.write("docs/arquivo \(i).txt", "conteúdo \(i)") }
        h.write("raiz.md", "# Olá")
        h.waitFor("not configured") { $0.overall == .notConfigured }
        h.choose(mp)
        #expect(h.add(h.source) == [.added(name: "Trabalho")])
        let mirror = mp + "/Mirror/Trabalho"

        var snap = h.waitFor("first copy") { $0.overall == .synced }
        #expect(snap.folders.first?.fileCount == 31)
        #expect(snap.folders.first?.initialDone == true)
        #expect(FileManager.default.fileExists(atPath: mirror + "/docs/arquivo 29.txt"))

        // Real-time: FSEvents → copy.
        h.write("novo.txt", "tempo real", age: 5)
        #expect(h.waitForFile(mirror + "/novo.txt"), "new file mirrored by FSEvents")
        try FileManager.default.removeItem(atPath: h.source + "/raiz.md")
        #expect(h.waitForFile(mirror + "/raiz.md", exists: false), "deletion mirrored")
        h.waitFor("synced after events") { $0.overall == .synced }

        // Disconnect: no error, waits.
        img.detach()
        h.volumes.set([])
        h.service.simulate(.volumeUnmounted(mp))
        snap = h.waitFor("waiting device") { $0.overall == .waitingDevice }
        #expect(snap.message.contains("retomada automaticamente"))
        #expect(!FileManager.default.fileExists(atPath: mp + "/Mirror"), "never recreates the mount path on the internal disk")

        // Changes while away.
        h.write("durante-ausencia.txt", "x")
        try FileManager.default.removeItem(atPath: h.source + "/docs/arquivo 0.txt")
        Thread.sleep(forTimeInterval: 1.5)

        // Impostor: another device with the SAME name.
        let impostor = try DiskImage(fs: "APFS", name: volName, in: h.base)
        h.volumes.set([impostor.mountPath!])
        h.service.simulate(.volumeMounted(impostor.mountPath!))
        Thread.sleep(forTimeInterval: 2)
        snap = h.service.currentSnapshot()
        #expect(snap.overall == .waitingDevice)
        #expect(!FileManager.default.fileExists(atPath: impostor.mountPath! + "/Mirror"), "impostor untouched")
        impostor.detach()

        // Reconnect the right device: reconcile what happened meanwhile.
        try img.attach()
        let mp2 = img.mountPath!
        h.volumes.set([mp2])
        h.service.simulate(.volumeMounted(mp2))
        h.waitFor("resynced") { $0.overall == .synced && $0.device?.isConnected == true }
        let mirror2 = mp2 + "/Mirror/Trabalho"
        #expect(FileManager.default.fileExists(atPath: mirror2 + "/durante-ausencia.txt"))
        #expect(!FileManager.default.fileExists(atPath: mirror2 + "/docs/arquivo 0.txt"))

        let kinds = Set(h.service.store.activities(ActivityFilter(limit: 1000)).map(\.kind))
        #expect(kinds.isSuperset(of: [.copied, .deleted, .deviceDisconnected, .deviceConnected, .syncResumed]))
        h.service.stop()
    }

    @Test("1.5.0/1.6.2: pasta em alteração contínua é reconhecida, segurada até parar e nada se perde", .timeLimit(.minutes(4)))
    func continuousChanges() throws {
        // Scaled-down limits (FSEvents delivers about one batch per second): 1 s slots, 3 active slots and 20 events
        // in 10 s; checked every 10 s, released when quiet for 4 s at a check (1.6.2).
        let limits = ChurnMonitor.Limits(slot: 1, window: 10, minActiveSlots: 3, minEvents: 20, calm: 4, checkInterval: 10)
        let h = try ServiceHarness(churn: limits)
        let img = try DiskImage(fs: "APFS", name: "MirrorChurn-\(Int.random(in: 1000...9999))", in: h.base)
        let mp = img.mountPath!
        h.volumes.set([mp])
        h.service.start()
        h.write("base.txt", "base")
        h.waitFor("not configured") { $0.overall == .notConfigured }
        h.choose(mp)
        #expect(h.add(h.source) == [.added(name: "Trabalho")])
        let mirror = mp + "/Mirror/Trabalho"
        h.waitFor("first copy") { $0.overall == .synced }

        let start = Date()
        let seconds = { (d: Date?) in d.map { String(format: "%.1f s", $0.timeIntervalSince(start)) } ?? "never" }
        func entered() -> Date? {
            h.service.store.activities(ActivityFilter(kinds: [.info], limit: 100))
                .filter { $0.message.contains("alterada continuamente") }.map(\.timestamp).min()
        }

        // 1. A build-like stream (many directories changed every 0.25 s) until the service recognizes it.
        var n = 0
        var recognized: Date?
        while Date().timeIntervalSince(start) < 30, recognized == nil {
            for d in 0..<8 { h.write("build/d\(d)/f\(n).o", "\(n)", age: 5) }
            n += 1
            Thread.sleep(forTimeInterval: 0.25)
            recognized = entered()
        }
        #expect(recognized != nil, "a sustained, large stream of changes is recognized (stream ran \(seconds(Date())))")

        // 2. Still changing, lightly: no calm, so the folder stays held back. A sync already running shows "syncing"
        // and, under load, can take tens of seconds; once it ends the folder must show "changing". Then, for more
        // than two checks (10 s each), nothing runs: a check that finds the folder changing does nothing (1.6.2).
        var t = 0
        var shown: Date?
        while Date().timeIntervalSince(start) < 150, shown.map({ Date().timeIntervalSince($0) < 25 }) ?? true {
            h.write("build/trickle/t\(t).txt", "\(t)", age: 5)
            t += 1
            Thread.sleep(forTimeInterval: 0.5)
            if shown == nil, h.service.currentSnapshot().folders.first?.status == .changing { shown = Date() }
        }
        #expect(shown != nil, "a held-back folder shows it (recognized at \(seconds(recognized)), stream stopped at \(seconds(Date())))")
        if let shown {
            let during = h.service.store.activities(ActivityFilter(from: shown, kinds: [.syncCompleted], limit: 1000)).count
            #expect(during == 0, "no sync while it keeps changing (\(during) completed in 25 s)")
            #expect(h.service.currentSnapshot().folders.first?.status == .changing)
        }

        // 3. Held back, not lost: once the changes stop, everything written arrives on the device.
        let snap = h.waitFor("settled and synced", timeout: 90) { $0.overall == .synced }
        #expect(snap.folders.first?.status == .synced)
        #expect(FileManager.default.fileExists(atPath: mirror + "/build/d7/f\(n - 1).o"), "last burst mirrored")
        #expect(FileManager.default.fileExists(atPath: mirror + "/build/trickle/t\(t - 1).txt"), "last change mirrored")
        #expect(FileManager.default.fileExists(atPath: mirror + "/base.txt"))
        let activity = h.service.store.activities(ActivityFilter(kinds: [.info], limit: 100_000)).map(\.message)
        #expect(activity.contains { $0.contains("pararam") }, "leaving is recorded")
        h.service.stop()
    }

    @Test("exFAT: xattrs viram AppleDouble sem gerar exclusões; incremental estável", .timeLimit(.minutes(2)))
    func exfat() throws {
        let h = try ServiceHarness()
        let img = try DiskImage(fs: "ExFAT", name: "MIRX\(Int.random(in: 100...999))", in: h.base) // exFAT labels: max 11 chars
        let mp = img.mountPath!
        h.volumes.set([mp])
        h.service.start()
        h.write("com-xattr.txt", "x")
        setxattr(h.source + "/com-xattr.txt", "com.mirror.test", "valor", 5, 0, 0)
        h.write("Maiúsculas.TXT", "m")
        h.write("pasta/sub/a.txt", "a")
        symlink("pasta", h.source + "/atalho")
        h.choose(mp)
        _ = h.add(h.source)
        h.waitFor("exfat synced") { $0.overall == .synced }
        let mirror = mp + "/Mirror/Trabalho"
        var buf = [CChar](repeating: 0, count: 16)
        #expect(getxattr(mirror + "/com-xattr.txt", "com.mirror.test", &buf, 16, 0, 0) == 5)
        // Force a second full pass: nothing must change (10 ms mtime precision, AppleDouble ignored).
        let before = h.service.store.activities(ActivityFilter(kinds: [.copied, .updated, .deleted], limit: 1000)).count
        h.service.syncNow()
        Thread.sleep(forTimeInterval: 1)
        h.waitFor("exfat stable") { $0.overall == .synced }
        let after = h.service.store.activities(ActivityFilter(kinds: [.copied, .updated, .deleted], limit: 1000)).count
        #expect(before == after, "no re-copies or deletions on a second pass")
        h.service.stop()
    }

    @Test("Volume real é listado com UUID e capacidade")
    func inspector() throws {
        let base = NSTemporaryDirectory() + "mirror-insp-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: base) }
        let img = try DiskImage(fs: "APFS", name: "MirrorInsp", sizeMB: 100, in: base)
        let v = try #require(VolumeInspector.inspect(path: img.mountPath!))
        #expect(v.uuid != nil)
        #expect(v.fileSystemType == "apfs")
        #expect(v.totalCapacity > 50_000_000)
        #expect(!v.isReadOnly)
        img.detach()
    }
}
