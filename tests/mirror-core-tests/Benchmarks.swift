import Foundation
import os
import Testing
@testable import MirrorCore

/// Real measurements on temporary APFS disk images. Run with: MIRROR_BENCH=1 scripts/test.sh --filter Benchmarks
/// Results are printed (and appended to the file in $MIRROR_BENCH_OUT if set); nothing is asserted about speed.
@Suite("Benchmarks", .serialized, .enabled(if: ProcessInfo.processInfo.environment["MIRROR_BENCH"] != nil))
struct Benchmarks {
    static func residentMB() -> Double {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size) / 4
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count) }
        }
        return kr == KERN_SUCCESS ? Double(info.resident_size) / 1_048_576 : -1
    }

    static func cpuSeconds() -> Double {
        var u = rusage()
        getrusage(RUSAGE_SELF, &u)
        return Double(u.ru_utime.tv_sec) + Double(u.ru_utime.tv_usec) / 1e6 + Double(u.ru_stime.tv_sec) + Double(u.ru_stime.tv_usec) / 1e6
    }

    static func report(_ line: String) {
        print("BENCH " + line)
        if let out = ProcessInfo.processInfo.environment["MIRROR_BENCH_OUT"],
           let h = FileHandle(forWritingAtPath: out) ?? { FileManager.default.createFile(atPath: out, contents: nil); return FileHandle(forWritingAtPath: out) }() {
            h.seekToEndOfFile(); h.write((line + "\n").data(using: .utf8)!); h.closeFile()
        }
    }

    func runner(_ s: Sandbox) -> (FolderMapping, DestinationContext) { (s.folder, s.ctx) }

    /// Sandbox whose destination is a mounted disk image (a different device than the source).
    func imageSandbox(sizeMB: Int) throws -> (Sandbox, DiskImage) {
        let s = try Sandbox()
        let img = try DiskImage(fs: "APFS", name: "MirrorBench\(Int.random(in: 100...999))", sizeMB: sizeMB, in: s.base)
        let vol = VolumeInspector.inspect(path: img.mountPath!)!
        let root = img.mountPath! + "/Mirror"
        try FileManager.default.createDirectory(atPath: root + "/.mirror/tmp", withIntermediateDirectories: true)
        s.ctx = DestinationContext(volumePath: img.mountPath!, rootPath: DestinationGuard.realPath(root)!, deviceID: vol.deviceID, caps: vol.capabilities)
        return (s, img)
    }

    /// File counts to measure; `MIRROR_BENCH_FILES=10000` (or `1000,10000`) runs only those.
    static let fileCounts: [Int] = {
        let chosen = (ProcessInfo.processInfo.environment["MIRROR_BENCH_FILES"] ?? "")
            .split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        return chosen.isEmpty ? [1_000, 10_000, 100_000] : chosen
    }()

    @Test(arguments: Benchmarks.fileCounts)
    func manySmallFiles(count: Int) throws {
        let (s, img) = try imageSandbox(sizeMB: max(400, count / 100 * 2))
        defer { img.detach() }
        let t0 = Date()
        for i in 0..<count {
            s.write("d\(i % 100)/s\(i % 7)/arquivo-\(i).txt", "conteúdo do arquivo \(i) " + String(repeating: "x", count: i % 200))
        }
        let created = Date().timeIntervalSince(t0)
        let mem0 = Self.residentMB(), cpu0 = Self.cpuSeconds()
        var t = Date()
        let first = s.sync()
        let firstTime = Date().timeIntervalSince(t)
        let cpuFirst = Self.cpuSeconds() - cpu0
        let memAfter = Self.residentMB()
        #expect(first.copied == count)
        t = Date()
        let cpu1 = Self.cpuSeconds()
        let second = s.sync()
        let noop = Date().timeIntervalSince(t)
        let cpuNoop = Self.cpuSeconds() - cpu1
        #expect(second.changes == 0)
        // 1% changed
        for i in stride(from: 0, to: count, by: 100) { s.write("d\(i % 100)/s\(i % 7)/arquivo-\(i).txt", "mudou \(i)", age: 10) }
        t = Date()
        let third = s.sync()
        let incr = Date().timeIntervalSince(t)
        #expect(third.updated == count / 100)
        Self.report(String(format: "files=%d create=%.1fs first=%.2fs (%.0f files/s, cpu %.2fs) noop_full_scan=%.2fs (cpu %.2fs) incr_1pct=%.2fs rss_before=%.0fMB rss_after=%.0fMB",
                           count, created, firstTime, Double(count) / firstTime, cpuFirst, noop, cpuNoop, incr, mem0, memAfter))
    }

    @Test func largeFile() throws {
        let size = 3 << 30 // 3 GiB
        let (s, img) = try imageSandbox(sizeMB: 3600)
        defer { img.detach() }
        let path = s.source + "/grande.bin"
        // Non-sparse file with real content written in 8 MiB chunks.
        FileManager.default.createFile(atPath: path, contents: nil)
        let h = FileHandle(forWritingAtPath: path)!
        var chunk = [UInt8](repeating: 0, count: 8 << 20)
        for i in 0..<(size / chunk.count) {
            for j in stride(from: 0, to: chunk.count, by: 4096) { chunk[j] = UInt8(truncatingIfNeeded: i &+ j) }
            h.write(Data(chunk))
        }
        h.closeFile()
        s.setAge("grande.bin", 60)
        let mem0 = Self.residentMB()
        let peakBox = OSAllocatedUnfairLock(initialState: mem0)
        let sampler = Thread { while !Thread.current.isCancelled { let m = Self.residentMB(); peakBox.withLock { $0 = max($0, m) }; usleep(50_000) } }
        sampler.start()
        let t = Date()
        let o = s.sync()
        let dt = Date().timeIntervalSince(t)
        sampler.cancel()
        let peak = peakBox.withLock { $0 }
        #expect(o.copied == 1)
        Self.report(String(format: "large_file=%.1fGiB time=%.1fs throughput=%.0fMB/s rss_before=%.0fMB rss_peak=%.0fMB",
                           Double(size) / 1_073_741_824, dt, Double(size) / 1_048_576 / dt, mem0, peak))
        try? FileManager.default.removeItem(atPath: path)
    }

    /// O-1: work done only for the interface while a job runs, with the interface visible and with every
    /// window closed. Same job both times: 4,000 small files and one 400 MB file on an APFS image.
    @Test func interfaceCost() throws {
        for visible in [true, false] {
            let h = try ServiceHarness()
            let img = try DiskImage(fs: "APFS", name: "MirrorUI\(Int.random(in: 100...999))", sizeMB: 700, in: h.base)
            defer { img.detach() }
            h.volumes.set([img.mountPath!])
            let count = OSAllocatedUnfairLock(initialState: 0)
            h.service.onSnapshot = { _ in count.withLock { $0 += 1 } }
            h.service.setInterfaceVisible(visible)
            h.service.start()
            for i in 0..<4000 { h.write("d\(i % 40)/f\(i).txt", String(repeating: "x", count: 200 + i % 500)) }
            let big = h.source + "/grande.bin"
            FileManager.default.createFile(atPath: big, contents: nil)
            let fh = FileHandle(forWritingAtPath: big)!
            let chunk = Data(repeating: 7, count: 4 << 20)
            for _ in 0..<100 { fh.write(chunk) }
            fh.closeFile()
            var times = [timespec(tv_sec: Int(Date().timeIntervalSince1970) - 60, tv_nsec: 0), timespec(tv_sec: Int(Date().timeIntervalSince1970) - 60, tv_nsec: 0)]
            utimensat(AT_FDCWD, big, &times, 0)
            h.choose(img.mountPath!)
            count.withLock { $0 = 0 }
            let cpu0 = Self.cpuSeconds(), t0 = Date()
            _ = h.add(h.source)
            h.waitFor("first copy", timeout: 300) { $0.overall == .synced }
            let dt = Date().timeIntervalSince(t0), cpu = Self.cpuSeconds() - cpu0
            let n = count.withLock { $0 }
            // Cost of one snapshot (database queries + assembly), measured directly.
            let b0 = Self.cpuSeconds()
            for _ in 0..<200 { _ = h.service.currentSnapshot() }
            let per = (Self.cpuSeconds() - b0) / 200
            Self.report(String(format: "interface_%@ job=%.1fs snapshots=%d (%.1f/s) process_cpu=%.2fs snapshot_cost=%.2fms rss=%.0fMB",
                               visible ? "visible" : "closed", dt, n, Double(n) / dt, cpu, per * 1000, Self.residentMB()))
            if !visible { #expect(Double(n) / dt < 1, "no periodic refresh without an interface") }
        }
    }
}


extension Benchmarks {
    @Test func eventBatch() {
        for count in [1_000, 5_000] {
            let dirty = Set((0..<count).map { SyncScope(path: "projetos/build/modulo-\($0)", recursive: true) })
            let scopes = Array(dirty)
            var samples = [Double]()
            for _ in 0..<3 {
                let start = ProcessInfo.processInfo.systemUptime
                let remaining = MirrorService.remainingDirty(dirty, after: scopes)
                let reduced = SyncScope.coalesce(scopes)
                samples.append((ProcessInfo.processInfo.systemUptime - start) * 1000)
                #expect(remaining.isEmpty && reduced.count == count)
            }
            Self.report(String(format: "scopes=%d median_ms=%.2f", count, samples.sorted()[1]))
        }
    }

    @Test func issueBatch() throws {
        let s = try Sandbox()
        for i in 0..<2000 {
            _ = s.store.upsertIssue(folderID: s.folder.id, relativePath: "file-\(i)",
                                    failure: SyncFailure(.busy, side: .source, detail: "benchmark"))
        }
        let start = ProcessInfo.processInfo.systemUptime
        let resolved = s.store.pruneIssues(folderID: s.folder.id, scopes: [.full], keeping: [])
        let elapsed = ProcessInfo.processInfo.systemUptime - start
        #expect(resolved.count == 2000)
        Self.report(String(format: "issues=2000 prune_ms=%.2f", elapsed * 1000))
    }

    /// Measure status assembly alone, without a connected volume or new filesystem events.
    @Test func statusScaling() throws {
        for count in [1, 10, 100] {
            let fm = FileManager.default
            let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try fm.createDirectory(at: dir, withIntermediateDirectories: false)
            defer { try? fm.removeItem(at: dir) }
            let defaults = try #require(UserDefaults(suiteName: dir.path + "/prefs"))
            defer { defaults.synchronize() }
            let folders = (0..<count).map {
                FolderMapping(sourcePath: dir.path + "/src/\($0)", sourceInode: 1, destinationName: "f\($0)")
            }
            let env = MirrorService.Environment(supportDirectory: dir, preferences: Preferences(defaults: defaults),
                                                observeSystemEvents: false, watchFiles: false, volumes: { [] })
            try ConfigStore(directory: env.supportDirectory).save(AppConfig(folders: folders))
            let service = try MirrorService(environment: env)
            service.start()
            defer { service.stop() }
            try #require(service.currentSnapshot().folders.count == count)
            var samples: [Double] = []
            for _ in 0..<5 {
                let start = ProcessInfo.processInfo.systemUptime
                for _ in 0..<200 { _ = service.currentSnapshot() }
                samples.append((ProcessInfo.processInfo.systemUptime - start) * 1000 / 200)
            }
            Self.report(String(format: "folders=%d status_ms=%.4f", count, samples.sorted()[2]))
        }
    }
}
