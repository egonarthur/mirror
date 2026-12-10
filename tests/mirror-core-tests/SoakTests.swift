import Foundation
import Testing
@testable import MirrorCore

/// Continuous-use soak: the real service on a disk image under constant changes, periodic
/// disconnections and sleep/wake, sampling resources. Run with `MIRROR_SOAK=<minutes> scripts/test.sh --disk --filter Soak`.
/// Nothing is asserted about absolute numbers; growth trends are printed (SOAK lines) for the report.
@Suite("Resistência (uso contínuo)", .serialized,
       .enabled(if: ProcessInfo.processInfo.environment["MIRROR_SOAK"] != nil && ProcessInfo.processInfo.environment["MIRROR_DISK_TESTS"] != nil))
struct SoakTests {
    static func openFDs() -> Int { (try? FileManager.default.contentsOfDirectory(atPath: "/dev/fd").count) ?? -1 }

    static func threadCount() -> Int {
        var list: thread_act_array_t?
        var count: mach_msg_type_number_t = 0
        guard task_threads(mach_task_self_, &list, &count) == KERN_SUCCESS, let list else { return -1 }
        vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: list)), vm_size_t(Int(count) * MemoryLayout<thread_t>.stride))
        return Int(count)
    }

    @Test("Uso contínuo com alterações, desconexões e repouso")
    func soak() throws {
        let minutes = Double(ProcessInfo.processInfo.environment["MIRROR_SOAK"] ?? "") ?? 10
        let h = try ServiceHarness()
        let img = try DiskImage(fs: "APFS", name: "MirrorSK-\(Int.random(in: 1000...9999))", sizeMB: 300, in: h.base)
        h.volumes.set([img.mountPath!])
        h.service.start()
        for i in 0..<200 { h.write("base/f\(i).txt", String(repeating: "x", count: i * 10)) }
        h.choose(img.mountPath!)
        _ = h.add(h.source)
        h.waitFor("first copy") { $0.overall == .synced }

        var rng = SeededRNG(seed: 99)
        let start = Date()
        let end = start.addingTimeInterval(minutes * 60)
        var nextSample = start, nextSleep = start.addingTimeInterval(45), nextUnplug = start.addingTimeInterval(90)
        var samples: [String] = []
        var ops = 0
        let dbPath = h.base + "/support/mirror.sqlite"
        func sample() {
            h.service.store.flush()
            let db = ((try? FileManager.default.attributesOfItem(atPath: dbPath)[.size] as? Int) ?? 0)
                + ((try? FileManager.default.attributesOfItem(atPath: dbPath + "-wal")[.size] as? Int) ?? 0)
            let line = String(format: "t=%4.0fs rss=%.1fMB fds=%d threads=%d db=%.1fKB ops=%d status=%@",
                              Date().timeIntervalSince(start), Benchmarks.residentMB(), Self.openFDs(), Self.threadCount(),
                              Double(db) / 1024, ops, h.service.currentSnapshot().overall.title)
            samples.append(line)
            print("SOAK " + line)
        }
        while Date() < end {
            // Constant churn over a bounded set of files.
            let i = Int.random(in: 0..<300, using: &rng)
            let rel = "churn/d\(i % 10)/f\(i).txt"
            if Bool.random(using: &rng) { h.write(rel, String(repeating: "y", count: Int.random(in: 0...4000, using: &rng)), age: 5) }
            else { unlink(h.source + "/" + rel) }
            ops += 1
            Thread.sleep(forTimeInterval: 0.1)
            let now = Date()
            if now >= nextSample { sample(); nextSample = now.addingTimeInterval(30) }
            if now >= nextSleep {
                h.service.simulate(.willSleep); Thread.sleep(forTimeInterval: 1); h.service.simulate(.didWake)
                nextSleep = now.addingTimeInterval(120)
            }
            if now >= nextUnplug {
                let old = img.mountPath!
                img.detach(); h.volumes.set([]); h.service.simulate(.volumeUnmounted(old))
                Thread.sleep(forTimeInterval: 3)
                try img.attach(); h.volumes.set([img.mountPath!]); h.service.simulate(.volumeMounted(img.mountPath!))
                nextUnplug = now.addingTimeInterval(180)
            }
        }
        // Converge and verify content.
        for rel in (FileManager.default.enumerator(atPath: h.source)?.allObjects as? [String] ?? []) {
            let t = Date().addingTimeInterval(-60).timeIntervalSince1970
            var times = [timespec(tv_sec: Int(t), tv_nsec: 0), timespec(tv_sec: Int(t), tv_nsec: 0)]
            utimensat(AT_FDCWD, h.source + "/" + rel, &times, AT_SYMLINK_NOFOLLOW)
        }
        h.service.syncNow()
        h.waitFor("converged", timeout: 120) { $0.overall == .synced && $0.issues.isEmpty }
        sample()
        let src = treeHashes(h.source), dst = treeHashes(img.mountPath! + "/Mirror/Trabalho")
        #expect(src == dst, "mirror differs after soak")
        h.service.stop()
    }
}
