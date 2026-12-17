import Foundation
import CryptoKit

/// Compares the content (SHA-256) of files that metadata says are identical. Detects silent
/// corruption or changes that preserved size and date. Divergent copies are replaced from the source.
/// Low priority, cancellable, streams files in 1 MiB chunks without caching.
///
/// Traversal order is deterministic (in each directory: files by name bytes, then subdirectories by name
/// bytes), and the resume point is the **path** of the last verified file, so an interrupted audit resumes
/// exactly after it even if files were added or removed meanwhile.
public final class IntegrityAuditor {
    public struct Result: Sendable {
        public var filesChecked = 0
        public var bytesChecked: Int64 = 0
        public var mismatches: [String] = []
        public var repaired = 0
        /// Items that could not be verified (folder not listable, source unreadable). Never counted as checked.
        public var notVerified = 0
        public var cancelled: CancellationToken.Reason?
        /// The device failed or is no longer the validated one: the round must stop.
        public var deviceFailure: SyncFailure?
        /// Last file of the traversal fully handled (verified, repaired or found unverifiable) — resume point.
        public var lastCompleted: String?
        public var finished: Bool { cancelled == nil && deviceFailure == nil }
    }

    /// Date given to a copy whose content is known to differ and could not be replaced: the ordinary sync
    /// then sees it as different and recopies it, with its retries, instead of believing it is up to date.
    /// 1980-01-01 is representable on every supported format.
    static let divergentCopyMtimeNs: Int64 = 315_532_800 * 1_000_000_000

    let folder: FolderMapping
    private(set) var ctx: DestinationContext
    private(set) var ops: DestinationOps
    let store: MirrorStore
    let exclusions: ExclusionMatcher
    let srcRoot: String
    private(set) var dstRoot: String
    private var result = Result()
    private let resumeAfter: String?
    /// Asks the audit to stop at the end of the current file (other work is waiting). Unlike `cancel`,
    /// never interrupts a file in the middle, so even a huge file is eventually verified.
    private let yield: CancellationToken?
    private let checkpoint: ((Result) -> Void)?
    private let checkpointInterval: TimeInterval
    private var lastCheckpoint = Date()
    private var filesThisRun = 0

    public init(folder: FolderMapping, ctx: DestinationContext, store: MirrorStore, progress: JobProgress, cancel: CancellationToken,
                yield: CancellationToken? = nil, resumeAfter: String? = nil,
                checkpointInterval: TimeInterval = 30, checkpoint: ((Result) -> Void)? = nil) {
        self.resumeAfter = resumeAfter
        self.yield = yield
        self.checkpoint = checkpoint
        self.checkpointInterval = checkpointInterval
        self.folder = folder
        self.ctx = ctx
        self.ops = DestinationOps(ctx: ctx, progress: progress, cancel: cancel)
        self.store = store
        self.exclusions = ExclusionMatcher(folder.exclusions)
        self.srcRoot = folder.sourcePath
        self.dstRoot = ctx.destination(of: folder)
    }

    public func run() -> Result {
        ops.progress.begin(folderID: folder.id, phase: .auditing)
        defer { ops.progress.reset() }
        result.lastCompleted = resumeAfter
        do {
            try DestinationGuard.verifyIdentity(ctx)
            if folder.mirrorsVolumeRoot == true {
                let ownership = try RootOwnership(ctx, folder: folder)
                ownership.prepareSource(try TreeScanner.list(srcRoot, side: .source))
                ctx = ctx.managing(ctx.volumeRealPath); ctx.rootOwnership = ownership
                dstRoot = ctx.volumeRealPath
            } else {
                guard case .ready(let path) = try ManagedFolder.locate(ctx, folder),
                      folder.destinationStamp == nil || folder.destinationStamp == DestinationGuard.stamp(path) else {
                    result.notVerified += 1
                    return result
                }
                ctx = ctx.managing(path); dstRoot = path
            }
            try DestinationGuard.verifyManagedArea(ctx)
            ops = DestinationOps(ctx: ctx, progress: ops.progress, cancel: ops.cancel)
            try audit("")
        } catch let c as OperationCancelled {
            result.cancelled = c.reason
        } catch let f as SyncFailure {
            store.tech(.warning, "integrity", "audit of \(folder.displayName) stopped: \(f)")
            result.deviceFailure = f.kind.isGlobal ? f : DestinationGuard.lost(f.detail)
        } catch {
            result.deviceFailure = DestinationGuard.lost("audit: \(error)")
        }
        return result
    }

    // MARK: Order

    private static func precedes(_ a: [UInt8], _ b: [UInt8]) -> Bool { a.lexicographicallyPrecedes(b) }

    /// Whether file `a` comes at or before file `b` in the traversal order (files of a directory before
    /// its subdirectories; names compared by bytes).
    public static func traversalOrderLE(_ a: String, _ b: String) -> Bool {
        let ca = a.split(separator: "/", omittingEmptySubsequences: false).map { Array($0.utf8) }
        let cb = b.split(separator: "/", omittingEmptySubsequences: false).map { Array($0.utf8) }
        var i = 0
        while i < ca.count && i < cb.count {
            let aIsFile = i == ca.count - 1, bIsFile = i == cb.count - 1
            if aIsFile != bIsFile { return aIsFile } // at this level, a file comes before any directory
            if ca[i] != cb[i] { return precedes(ca[i], cb[i]) }
            if aIsFile { return true } // same file
            i += 1
        }
        return true
    }

    /// Whether a whole subdirectory lies before the resume point (nothing in it is left to verify).
    private func subtreeDone(_ dirRel: String) -> Bool {
        guard let cursor = resumeAfter else { return false }
        let cd = dirRel.split(separator: "/").map { Array($0.utf8) }
        let cc = cursor.split(separator: "/", omittingEmptySubsequences: false).map { Array($0.utf8) }
        for i in 0..<cd.count {
            guard i < cc.count else { return false }
            if i == cc.count - 1 { return false } // the cursor is a file at this level: files come first, the directory is after
            if cd[i] != cc[i] { return Self.precedes(cd[i], cc[i]) }
        }
        return false // the cursor is inside this directory
    }

    // MARK: Traversal

    private func audit(_ rel: String) throws {
        if let r = ops.cancel.reason { throw OperationCancelled(reason: r) }
        let srcPath = rel.isEmpty ? srcRoot : srcRoot + "/" + rel
        let dstPath = rel.isEmpty ? dstRoot : dstRoot + "/" + rel
        if ctx.rootOwnership != nil, (try? DestinationGuard.verifyDirectory(dstPath, ctx)) == nil { result.notVerified += 1; return }
        guard var src = try? TreeScanner.list(srcPath, side: .source),
              var dst = try? TreeScanner.list(dstPath, side: .destination) else {
            if !DestinationGuard.isRootAlive(ctx) { throw DestinationGuard.lost("audit listing \(dstPath)") }
            result.notVerified += 1
            store.tech(.warning, "integrity", "not verified (listing failed): \(folder.displayName)/\(rel)")
            return
        }
        if rel.isEmpty, let ownership = ctx.rootOwnership { ownership.filter(&src, &dst) }
        src.entries.sort { Self.precedes(Array($0.name.utf8), Array($1.name.utf8)) }
        let plan = Planner.diff(source: src, destination: dst, context: PlanContext(caps: ctx.caps, exclusions: exclusions, directory: rel))
        result.notVerified += src.unreadable.count
        let differing = Set(plan.updates.map(\.src.name) + plan.copies.map(\.name) + plan.issues.map(\.name))
        let dstByKey = Dictionary(dst.entries.map { (NameFolding.key($0.name, caseSensitive: ctx.caps.caseSensitive), $0) },
                                  uniquingKeysWith: { a, _ in a })
        for e in src.entries where e.kind == .file && !e.isDataless && !differing.contains(e.name) {
            let childRel = RelPath.join(rel, e.name)
            if exclusions.isExcluded(relativePath: childRel, name: e.name, isDirectory: false) { continue }
            guard let d = dstByKey[NameFolding.key(e.name, caseSensitive: ctx.caps.caseSensitive)], d.kind == .file else { continue }
            if let cursor = resumeAfter, Self.traversalOrderLE(childRel, cursor) { continue } // verified in an earlier run
            if let r = ops.cancel.reason { throw OperationCancelled(reason: r) }
            // Sync work is waiting: stop between files, never in the middle of one, and only after at least
            // one file in this run (guaranteed progress).
            if filesThisRun > 0, yield?.isCancelled == true { throw OperationCancelled(reason: .superseded) }
            try verify(e, d, rel: childRel, srcPath: srcPath, dstPath: dstPath)
            filesThisRun += 1
            result.lastCompleted = childRel
            if let checkpoint, Date().timeIntervalSince(lastCheckpoint) >= checkpointInterval {
                lastCheckpoint = Date()
                checkpoint(result)
            }
        }
        for dir in plan.existingDirs.sorted(by: { Self.precedes(Array($0.src.name.utf8), Array($1.src.name.utf8)) }) {
            let childRel = RelPath.join(rel, dir.src.name)
            if subtreeDone(childRel) { continue }
            try audit(childRel)
        }
    }

    private func verify(_ e: DirEntry, _ d: DirEntry, rel childRel: String, srcPath: String, dstPath: String) throws {
        ops.progress.beginItem(e.name, bytes: e.size)
        let srcHash = try Self.sha256(srcPath + "/" + e.name, cancel: ops.cancel, progress: ops.progress)
        let dstHash = try Self.sha256(dstPath + "/" + d.name, cancel: ops.cancel, progress: ops.progress)
        ops.progress.endItem(bytes: e.size)
        guard let srcHash else {
            // The original cannot be read now: nothing can be concluded about the copy.
            result.notVerified += 1
            return
        }
        if dstHash == nil, !DestinationGuard.isRootAlive(ctx) { throw DestinationGuard.lost("audit read \(dstPath)") }
        result.filesChecked += 1
        result.bytesChecked += e.size
        // An unreadable copy on the device is a divergence (typical of a damaged medium): it is rewritten.
        if let dstHash, dstHash == srcHash { return }
        // Re-check that the source did not simply change while hashing.
        var st = stat()
        guard lstat(srcPath + "/" + e.name, &st) == 0, Int64(st.st_size) == e.size,
              TreeScanner.timespecNs(st.st_mtimespec) == e.mtimeNs else { return }
        result.mismatches.append(childRel)
        store.tech(.warning, "integrity", "content \(dstHash == nil ? "unreadable on device" : "mismatch"): \(folder.displayName)/\(childRel)")
        try DestinationGuard.verifyIdentity(ctx)
        do {
            _ = try ops.copyFile(from: srcPath + "/" + e.name, to: dstPath + "/" + d.name)
            result.repaired += 1
            store.record(ActivityEntry(kind: .integrity, result: .completed, folderID: folder.id, folderName: folder.displayName,
                                       fileName: e.name, relativePath: childRel, sourcePath: srcPath + "/" + e.name,
                                       destinationPath: dstPath + "/" + d.name, size: e.size,
                                       message: "A cópia de \(e.name) estava diferente do original e foi substituída."))
        } catch let f as SyncFailure {
            if f.kind.isGlobal { throw f }
            // The copy is known to be wrong: make it look different to the ordinary sync, which will recopy it
            // with its retries and only report it as synchronized once that really happened.
            let sentinel = abs(e.mtimeNs - Self.divergentCopyMtimeNs) < 2 * 86_400 * 1_000_000_000
                ? Self.divergentCopyMtimeNs + 2 * 86_400 * 1_000_000_000 : Self.divergentCopyMtimeNs
            if !ops.setModificationTime(dstPath + "/" + d.name, mtimeNs: sentinel) {
                store.tech(.error, "integrity", "could not mark divergent copy \(folder.displayName)/\(childRel); next audit will retry")
            }
            _ = store.upsertIssue(folderID: folder.id, relativePath: childRel, failure: f)
        }
    }

    /// Streams a file through SHA-256. Returns nil if it cannot be read.
    static func sha256(_ path: String, cancel: CancellationToken, progress: JobProgress?) throws -> SHA256.Digest? {
        let fd = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        _ = fcntl(fd, F_NOCACHE, 1)
        var hasher = SHA256()
        let chunk = 1 << 20
        let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: chunk, alignment: 16)
        defer { buffer.deallocate() }
        var total: Int64 = 0
        while true {
            if let r = cancel.reason { throw OperationCancelled(reason: r) }
            let n = read(fd, buffer.baseAddress, chunk)
            if n < 0 { if errno == EINTR { continue }; return nil }
            if n == 0 { break }
            hasher.update(bufferPointer: UnsafeRawBufferPointer(rebasing: buffer[0..<n]))
            total += Int64(n)
            progress?.itemProgress(copied: total)
        }
        return hasher.finalize()
    }
}
