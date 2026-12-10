import Foundation
import CryptoKit
@testable import MirrorCore

/// Isolated sandbox: a temporary source tree and a temporary "device" directory.
/// Every destructive test runs here; nothing touches user files or real devices.
final class Sandbox {
    let base: String
    let source: String
    let volume: String
    let root: String
    let store: MirrorStore
    let progress = JobProgress()
    var ctx: DestinationContext
    var folder: FolderMapping

    init(caps: FileSystemCapabilities? = nil, name: String = "docs") throws {
        let tmp = DestinationGuard.realPath(NSTemporaryDirectory())!
        base = tmp + "/mirror-tests-" + UUID().uuidString
        source = base + "/src/" + name
        volume = base + "/vol"
        root = volume + "/Mirror"
        let fm = FileManager.default
        try fm.createDirectory(atPath: source, withIntermediateDirectories: true)
        try fm.createDirectory(atPath: root + "/.mirror/tmp", withIntermediateDirectories: true)
        var st = stat()
        stat(root, &st)
        let realCaps = caps ?? FileSystemCapabilities(type: "apfs", caseSensitive: Sandbox.isCaseSensitive(root))
        ctx = DestinationContext(volumePath: volume, rootPath: DestinationGuard.realPath(root)!, deviceID: Int32(st.st_dev), caps: realCaps)
        var sst = stat()
        stat(source, &sst)
        folder = FolderMapping(sourcePath: DestinationGuard.realPath(source)!, sourceInode: UInt64(sst.st_ino), destinationName: name)
        store = try MirrorStore(path: base + "/test.sqlite")
    }

    deinit {
        store.flush() // pending batched log writes must not land in a deleted directory
        // Restore permissions changed by tests before cleaning up.
        _ = try? FileManager.default.subpathsOfDirectory(atPath: base).forEach { chmod(base + "/" + $0, 0o755) }
        try? FileManager.default.removeItem(atPath: base)
    }

    static func isCaseSensitive(_ path: String) -> Bool {
        (try? URL(fileURLWithPath: path).resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey]).volumeSupportsCaseSensitiveNames) ?? false
    }

    var mirror: String { ctx.folderRoot(folder.destinationName) }

    @discardableResult
    func sync(_ scopes: [SyncScope] = [.full], policy: MassDeletionPolicy = .default, approved: Int = 0,
              cancel: CancellationToken = CancellationToken()) -> JobOutcome {
        let r = SyncRunner(folder: folder, ctx: ctx, store: store, progress: progress, cancel: cancel, policy: policy, approvedDeletions: approved)
        let o = r.run(scopes: scopes)
        store.flush()
        return o
    }

    // MARK: File helpers (all paths relative to the source or mirror root)

    func write(_ rel: String, _ content: String = "x", age: TimeInterval = 60, in base: String? = nil) {
        let path = (base ?? source) + "/" + rel
        try! FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try! content.data(using: .utf8)!.write(to: URL(fileURLWithPath: path))
        setAge(rel, age, in: base)
    }

    func writeBytes(_ rel: String, size: Int, seed: UInt8 = 1, age: TimeInterval = 60) {
        let path = source + "/" + rel
        try! FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        var bytes = [UInt8](repeating: 0, count: size)
        for i in stride(from: 0, to: size, by: 4096) { bytes[i] = seed &+ UInt8(truncatingIfNeeded: i / 4096) }
        let data = Data(bytes)
        try! data.write(to: URL(fileURLWithPath: path))
        setAge(rel, age)
    }

    func setAge(_ rel: String, _ age: TimeInterval, in base: String? = nil) {
        let path = (base ?? source) + "/" + rel
        let t = Date().addingTimeInterval(-age).timeIntervalSince1970
        var times = [timespec(tv_sec: Int(t), tv_nsec: 0), timespec(tv_sec: Int(t), tv_nsec: 0)]
        utimensat(AT_FDCWD, path, &times, AT_SYMLINK_NOFOLLOW)
    }

    func mkdir(_ rel: String) { try! FileManager.default.createDirectory(atPath: source + "/" + rel, withIntermediateDirectories: true) }
    func remove(_ rel: String) { try! FileManager.default.removeItem(atPath: source + "/" + rel) }
    func move(_ a: String, _ b: String) {
        let to = source + "/" + b
        try? FileManager.default.createDirectory(atPath: (to as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        Foundation.rename(source + "/" + a, to)
    }

    func mirrorHas(_ rel: String) -> Bool {
        var st = stat()
        return lstat(mirror + "/" + rel, &st) == 0
    }

    func mirrorContent(_ rel: String) -> String? { try? String(contentsOfFile: mirror + "/" + rel, encoding: .utf8) }

    func mirrorNames(_ rel: String = "") -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: rel.isEmpty ? mirror : mirror + "/" + rel)) ?? []).sorted()
    }

    /// Byte-level fingerprint of a tree: relative path → (type, size, mtime, mode, sha256).
    static func fingerprint(_ root: String) -> [String: String] {
        var out: [String: String] = [:]
        let fm = FileManager.default
        guard let e = fm.enumerator(atPath: root) else { return out }
        while let rel = e.nextObject() as? String {
            let p = root + "/" + rel
            var st = stat()
            lstat(p, &st)
            var h = ""
            if (st.st_mode & S_IFMT) == S_IFREG, let d = fm.contents(atPath: p) { h = SHA256.hash(data: d).description }
            if (st.st_mode & S_IFMT) == S_IFLNK { h = (try? fm.destinationOfSymbolicLink(atPath: p)) ?? "" }
            out[rel] = "\(st.st_mode)|\(st.st_size)|\(st.st_mtimespec.tv_sec).\(st.st_mtimespec.tv_nsec)|\(st.st_flags)|\(h)"
        }
        return out
    }

    /// Compares source and mirror content (names, types, sizes, content, links), ignoring dates of directories.
    func treesMatch(excluding: Set<String> = []) -> [String] {
        let fm = FileManager.default
        func list(_ root: String) -> [String: String] {
            var out: [String: String] = [:]
            guard let e = fm.enumerator(atPath: root) else { return out }
            while let rel = e.nextObject() as? String {
                if excluding.contains(where: { rel == $0 || rel.hasPrefix($0 + "/") }) { continue }
                let p = root + "/" + rel
                var st = stat()
                lstat(p, &st)
                switch st.st_mode & S_IFMT {
                case S_IFREG: out[rel] = "f|\(st.st_size)|\(SHA256.hash(data: fm.contents(atPath: p) ?? Data()).description)|\(st.st_mtimespec.tv_sec)"
                case S_IFLNK: out[rel] = "l|" + ((try? fm.destinationOfSymbolicLink(atPath: p)) ?? "")
                case S_IFDIR: out[rel] = "d"
                default: out[rel] = "o"
                }
            }
            return out
        }
        let a = list(source), b = list(mirror)
        var diffs: [String] = []
        for k in Set(a.keys).union(b.keys).sorted() where a[k] != b[k] {
            diffs.append("\(k): src=\(a[k] ?? "-") dst=\(b[k] ?? "-")")
        }
        return diffs
    }
}
