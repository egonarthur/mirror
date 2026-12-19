import Foundation

public struct HeldDeletion: Sendable, Hashable {
    public var folderID: UUID
    public var count: Int
    public var examples: [String]
}

/// Result of one job.
public struct JobOutcome: Sendable {
    public enum End: Sendable, Equatable {
        case completed
        case cancelled(CancellationToken.Reason)
        /// A failure that affects the whole destination (lost, full, read-only).
        case aborted(SyncFailure)
        /// The folder's source root is missing, unreadable or replaced. Nothing was done.
        case sourceUnavailable(SyncFailure)
    }
    public var end: End = .completed
    public var copied = 0, updated = 0, deleted = 0, moved = 0, renamed = 0, dirsCreated = 0, metadataFixed = 0
    public var bytes: Int64 = 0
    public var failures = 0
    public var heldDeletion: HeldDeletion?
    /// Issues that appeared or changed class during this job.
    public var newIssues: [Issue] = []
    public var resolvedIssues = 0
    /// Present only when the whole folder was scanned without unreadable areas.
    public var fullScan: (files: Int, bytes: Int64)?
    /// Estimated space the copy takes on the device after a complete pass (sizes rounded to its allocation unit).
    public var fullScanAllocated: Int64?
    public var durationMs = 0
    /// Identity of the folder's destination directory to remember (it was created, or verified for the first time).
    public var destinationStamp: String?
    /// The destination directory is not the one the copy was made in, and holds content: nothing was done.
    public var destinationReplaced = false

    public var changes: Int { copied + updated + deleted + moved + renamed }
}

/// Runs one job for one folder: scan, plan, execute. Runs entirely on the caller's thread
/// (the service's worker queue). Never writes outside the destination's managed root.
public final class SyncRunner {
    public static let bigFileThreshold: Int64 = 8 << 20

    let folder: FolderMapping
    /// Restricted to the folder's own destination once it is located (`ensureFolderRoot`).
    private(set) var ctx: DestinationContext
    private(set) var ops: DestinationOps
    let store: MirrorStore
    let policy: MassDeletionPolicy
    /// Deletions the user already approved (count). Allows a held batch through.
    let approvedDeletions: Int
    let exclusions: ExclusionMatcher
    let srcRoot: String
    private(set) var dstRoot: String

    private var outcome = JobOutcome()
    /// Known issues of this folder at job start (relative path → issue).
    private var knownIssues: [String: Issue]
    /// Areas that could not be read in this job: issues below them are neither resolved nor pruned.
    private var unreadAreas: [String] = []
    private var reported = Set<String>()
    private var pendingDeletions: [(rel: String, entry: DirEntry)] = []
    private var deferredCopies: [(rel: String, entry: DirEntry)] = []
    private var afterDeletionCopies: [(rel: String, entry: DirEntry)] = []
    /// Directories whose content changed: rel → source mtime, to restore directory dates at the end.
    private var touchedDirs: [String: Int64] = [:]
    private var dirMtimes: [String: Int64] = [:]
    private var scannedFiles = 0
    private var scannedBytes: Int64 = 0
    private var allocatedEstimate: Int64 = 0
    /// Allocation unit of the destination (cluster on exFAT/FAT, block on APFS).
    private let allocationUnit: Int64
    private var mirrorFiles = 0
    private var scanWasClean = true
    private var vanishedScopes: [SyncScope] = []
    /// Files with the same size and date whose source changed (ctime) after the copy was written.
    private var suspects: [(rel: String, src: DirEntry, dst: DirEntry)] = []
    private var suspectBytes: Int64 = 0
    /// Change-time detection needs a trustworthy ctime on both sides (APFS, HFS+).
    private let changeTimeTrusted: Bool
    /// Per-job budget of the change-time check; what exceeds it is checked by the next pass.
    static let suspectFileBudget = 2_000
    static let suspectByteBudget: Int64 = 4 << 30
    /// Above this size, a file that changed during its last copy is not retried before its scheduled time.
    static let busyBackoffSize: Int64 = 8 << 20

    public init(folder: FolderMapping, ctx: DestinationContext, store: MirrorStore, progress: JobProgress,
                cancel: CancellationToken, policy: MassDeletionPolicy, approvedDeletions: Int = 0) {
        self.folder = folder
        self.ctx = ctx
        self.ops = DestinationOps(ctx: ctx, progress: progress, cancel: cancel)
        self.store = store
        self.policy = policy
        self.approvedDeletions = approvedDeletions
        self.exclusions = ExclusionMatcher(folder.exclusions)
        self.srcRoot = folder.sourcePath
        self.dstRoot = ctx.destination(of: folder)
        self.knownIssues = Dictionary(store.issues(folderID: folder.id).map { ($0.relativePath, $0) }, uniquingKeysWith: { a, _ in a })
        var fs = statfs()
        let srcType = statfs(folder.sourcePath, &fs) == 0
            ? withUnsafeBytes(of: &fs.f_fstypename) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) } : ""
        self.changeTimeTrusted = Self.trustsChangeTime(ctx.caps.type) && Self.trustsChangeTime(srcType)
        var dfs = statfs()
        self.allocationUnit = statfs(ctx.rootPath, &dfs) == 0 && dfs.f_bsize > 0 ? Int64(dfs.f_bsize) : 4096
    }

    static func trustsChangeTime(_ fsType: String) -> Bool { fsType == "apfs" || fsType == "hfs" }

    /// Same size and date, but the source's status changed after the copy was written. A ctime in the future
    /// (clock set back) is ignored: it would otherwise trigger a check on every pass.
    static func isChangeTimeSuspect(src: DirEntry, dst: DirEntry, nowNs: Int64) -> Bool {
        src.kind == .file && src.size > 0 && !src.isDataless && dst.ctimeNs > 0 && src.ctimeNs > dst.ctimeNs && src.ctimeNs <= nowNs
    }

    private enum Abort: Error { case cancelled(CancellationToken.Reason), global(SyncFailure), sourceRoot(SyncFailure), folderBlocked(SyncFailure) }

    /// The device is alive and is still the one validated (marker token), else the job stops.
    private func verifyDevice() throws {
        do { try DestinationGuard.verifyIdentity(ctx) } catch { throw Abort.global(error) }
    }

    // MARK: - Entry point

    public func run(scopes requested: [SyncScope]) -> JobOutcome {
        let start = Date()
        let scopes = SyncScope.coalesce(requested)
        let isFull = scopes == [.full]
        ops.progress.begin(folderID: folder.id, phase: .scanning)
        defer { outcome.durationMs = Int(Date().timeIntervalSince(start) * 1000) }

        do {
            try checkSourceRoot()
            try verifyDevice()
            // Leftovers of interrupted transfers (crash, power loss) are removed on every full pass,
            // not only on reconnection. Safe: one job at a time writes to the destination.
            if isFull {
                let removed = DestinationOps.cleanTemporaryFiles(ctx)
                if removed > 0 { store.tech(.info, "sync", "removed \(removed) leftover temporary file(s)") }
            }
            try ensureFolderRoot()
            for scope in scopes {
                try processScope(scope)
            }
            ops.progress.phase(.copying)
            try runDeferredCopies()
            try runSuspectChecks()
            ops.progress.phase(.deleting)
            if !pendingDeletions.isEmpty { try verifyDevice() }
            try runDeletions()
            ops.progress.phase(.finishing)
            restoreDirectoryDates()
            ops.flushDevice()
            // Files seen in the source. With unreadable areas it is a lower bound, which is still the honest number.
            if isFull {
                outcome.fullScan = (scannedFiles, scannedBytes); outcome.fullScanAllocated = allocatedEstimate
                store.tech(.info, "storage", "\(folder.displayName): files=\(scannedFiles) bytes=\(scannedBytes) allocated≈\(allocatedEstimate) unit=\(allocationUnit)")
            }
            // Issues inside processed scopes that did not happen again are resolved.
            let keep = reported.union(knownIssues.keys.filter { path in unreadAreas.contains { area in
                area.isEmpty || path == area || path.hasPrefix(area + "/") } })
            let pruned = store.pruneIssues(folderID: folder.id, scopes: scopes + vanishedScopes, keeping: keep)
            for issue in pruned where issue.kind != .sourceVanished { logResolved(issue) }
        } catch let abort as Abort {
            switch abort {
            case .cancelled(let r): outcome.end = .cancelled(r)
            case .global(let f): outcome.end = .aborted(f)
            case .sourceRoot(let f): outcome.end = .sourceUnavailable(f)
            case .folderBlocked(let f): report("", f)
            }
            if outcome.changes > 0 { ops.flushDevice() }
        } catch {
            outcome.end = .aborted(SyncFailure(.unknown, side: .destination, detail: "unexpected: \(error)"))
        }
        ops.progress.reset()
        return outcome
    }

    // MARK: - Preconditions

    private func checkSourceRoot() throws {
        var st = stat()
        guard lstat(srcRoot, &st) == 0 else {
            let code = errno
            throw Abort.sourceRoot(SyncFailure(code == ENOENT ? .sourceVanished : .sourcePermission, side: .source, errno: code,
                                               detail: "source root \(srcRoot)", userMessage: "A pasta de origem não está acessível."))
        }
        guard (st.st_mode & S_IFMT) == S_IFDIR else {
            throw Abort.sourceRoot(SyncFailure(.sourceVanished, side: .source, detail: "source root is not a directory",
                                               userMessage: "A pasta de origem não está acessível."))
        }
        if folder.sourceInode != 0, UInt64(st.st_ino) != folder.sourceInode {
            throw Abort.sourceRoot(SyncFailure(.sourceVanished, side: .source, detail: "source root replaced (inode \(st.st_ino) != \(folder.sourceInode))",
                                               userMessage: "A pasta de origem foi substituída por outra pasta com o mesmo nome. Confirme antes de continuar."))
        }
        // Must be readable as a whole before anything is decided.
        if access(srcRoot, R_OK | X_OK) != 0 {
            throw Abort.sourceRoot(SyncFailure(.sourcePermission, side: .source, errno: errno, detail: "source root not readable",
                                               userMessage: "Sem permissão para ler a pasta de origem."))
        }
    }

    /// Locates (or creates) the folder's own destination directory, checks it is still the one the copy was
    /// made in, and from then on restricts every operation to it.
    private func ensureFolderRoot() throws {
        if folder.mirrorsVolumeRoot == true {
            do {
                let ownership = try RootOwnership(ctx, folder: folder)
                ownership.prepareSource(try TreeScanner.list(srcRoot, side: .source))
                ctx = ctx.managing(ctx.volumeRealPath)
                ctx.rootOwnership = ownership
                try DestinationGuard.verifyManagedArea(ctx)
                ops = DestinationOps(ctx: ctx, progress: ops.progress, cancel: ops.cancel)
                dstRoot = ctx.volumeRealPath
                return
            } catch let failure as SyncFailure {
                if failure.kind.isGlobal { throw Abort.global(failure) }
                throw Abort.folderBlocked(failure)
            }
        }
        let blocked = { (detail: String, message: String) in
            Abort.folderBlocked(SyncFailure(.incompatible, side: .destination, detail: detail, userMessage: message))
        }
        let shown = folder.relativeDestinationForDisplay
        var created = false
        let path: String
        do {
            switch try ManagedFolder.locate(ctx, folder) {
            case .ready(let p):
                path = p
            case .missing(let parent, let name):
                path = try ManagedFolder.create(ctx, parent: parent, name: name)
                created = true
            case .parentMissing(let parent):
                throw blocked("destination parent missing: \(parent)",
                              "A pasta onde a cópia fica (\"\((shown as NSString).deletingLastPathComponent)\") não foi encontrada no dispositivo. Ela pode ter sido renomeada ou apagada. Escolha outro destino ou recrie a pasta pelo Finder.")
            case .notDirectory(let p):
                // Something that is not ours occupies the folder's name: folder-level problem, never touched.
                throw blocked("folder root is not a directory: \(p)",
                              "Existe no dispositivo um item que não é uma pasta no lugar de \"\(shown)\". Renomeie-o ou remova-o pelo Finder.")
            }
        } catch let f as SyncFailure {
            if f.kind.isGlobal || !DestinationGuard.isRootAlive(ctx) { throw Abort.global(f.kind.isGlobal ? f : DestinationGuard.lost(f.detail)) }
            throw Abort.folderBlocked(f)
        }
        let restricted = ctx.managing(path)
        do { try DestinationGuard.verifyManagedArea(restricted) } catch { throw Abort.folderBlocked(error) }

        // The directory must still be the one the copy was made in. A different directory with content in it
        // (replaced, or another folder moved to its place) is never mirrored over: the user decides.
        let current = DestinationGuard.stamp(path)
        if created || folder.destinationStamp == nil && folder.destinationPath == nil {
            outcome.destinationStamp = current
        } else if folder.destinationStamp != current {
            switch ManagedFolder.isEffectivelyEmpty(path) {
            case true?:
                outcome.destinationStamp = current
            case false?:
                outcome.destinationReplaced = true
                throw blocked("destination \(path) stamp \(current ?? "-") expected \(folder.destinationStamp ?? "none")",
                              folder.destinationStamp == nil
                                ? "A pasta de destino \"\(shown)\" já tem arquivos que não foram copiados pelo Mirror. Nada foi alterado nela."
                                : "A pasta de destino \"\(shown)\" foi substituída por outra pasta com arquivos. Nada foi alterado nela.")
            case nil:
                if !DestinationGuard.isRootAlive(ctx) { throw Abort.global(DestinationGuard.lost("list \(path)")) }
                throw Abort.folderBlocked(SyncFailure.current(side: .destination, "list \(path)"))
            }
        }
        ctx = restricted
        ops = DestinationOps(ctx: restricted, progress: ops.progress, cancel: ops.cancel)
        dstRoot = path
    }

    // MARK: - Scanning and planning

    private func processScope(_ scope: SyncScope) throws {
        // Excluded areas are never created, copied or deleted, whatever asked for them.
        if exclusions.isInsideExcluded(scope.path) { return }
        if !scope.path.isEmpty, let ownership = ctx.rootOwnership {
            do { try ownership.verifyPath(dstRoot + "/" + scope.path, allowMissing: true) }
            catch { report(scope.path, error); return }
        }
        // Make sure every ancestor of the scope exists at the destination (it may be a brand-new subtree).
        if !scope.path.isEmpty {
            var srcSt = stat()
            guard lstat(srcRoot + "/" + scope.path, &srcSt) == 0, (srcSt.st_mode & S_IFMT) == S_IFDIR else {
                // The directory no longer exists on the source: its parent will reconcile it, and
                // pending items below it are moot.
                vanishedScopes.append(SyncScope(path: scope.path, recursive: true))
                let parent = RelPath.parent(scope.path)
                try processDirectory(parent, recursive: false)
                return
            }
            try ensureAncestors(scope.path)
        }
        try processDirectory(scope.path, recursive: scope.recursive)
    }

    /// Creates missing destination directories down to `rel`, checking each level on the source.
    private func ensureAncestors(_ rel: String) throws {
        var current = ""
        for part in rel.split(separator: "/") {
            current = RelPath.join(current, String(part))
            var st = stat()
            if lstat(dstRoot + "/" + current, &st) == 0 {
                if (st.st_mode & S_IFMT) == S_IFDIR { continue }
                // Something else is in the way: let the parent directory's plan fix it.
                try processDirectory(RelPath.parent(current), recursive: false)
                continue
            }
            var srcSt = stat()
            guard lstat(srcRoot + "/" + current, &srcSt) == 0 else { return }
            let mode = Planner.destinationMode(for: DirEntry(name: "", kind: .directory, mode: UInt16(srcSt.st_mode & 0o7777)))
            try perform(current) { try ops.makeDirectory(dstRoot + "/" + current, mode: mode) }
        }
    }

    private func processDirectory(_ rel: String, recursive: Bool) throws {
        try checkCancelled()
        ops.progress.tick()
        let srcPath = rel.isEmpty ? srcRoot : srcRoot + "/" + rel
        let dstPath = rel.isEmpty ? dstRoot : dstRoot + "/" + rel

        var srcListing: DirListing
        do {
            srcListing = try TreeScanner.list(srcPath, side: .source)
        } catch {
            if rel.isEmpty { throw Abort.sourceRoot(error) }
            scanWasClean = false
            if error.kind != .sourceVanished { report(rel, error); unreadAreas.append(rel) }
            return // Subtree unknown: nothing below it is created or deleted.
        }
        var dstListing: DirListing
        do {
            if ctx.rootOwnership != nil { try DestinationGuard.verifyDirectory(dstPath, ctx) }
            dstListing = try TreeScanner.list(dstPath, side: .destination)
        } catch {
            if !DestinationGuard.isRootAlive(ctx) { throw Abort.global(DestinationGuard.lost("listing \(dstPath)")) }
            scanWasClean = false
            report(rel, error)
            unreadAreas.append(rel)
            return
        }
        if rel.isEmpty, let ownership = ctx.rootOwnership { ownership.filter(&srcListing, &dstListing) }
        if !srcListing.complete { scanWasClean = false }
        for u in srcListing.unreadable {
            let r = u.name.isEmpty ? rel : RelPath.join(rel, u.name)
            report(r, u.failure)
            unreadAreas.append(r)
        }

        let plan = Planner.diff(source: srcListing, destination: dstListing,
                                context: PlanContext(caps: ctx.caps, exclusions: exclusions, directory: rel)) { side, name in
            let base = side == .source ? srcPath : dstPath
            return try? TreeScanner.list(base + "/" + name, side: side == .source ? .source : .destination).entries
        }
        scannedFiles += plan.sourceFileCount
        scannedBytes += plan.sourceBytes
        let unit = allocationUnit
        allocatedEstimate += srcListing.entries.reduce(Int64(0)) { sum, e in
            switch e.kind {
            case .file: return sum + (e.size + unit - 1) / unit * unit
            case .directory, .symlink: return sum + unit
            default: return sum
            }
        }
        mirrorFiles += plan.destinationFileCount
        if !plan.ignoredSpecial.isEmpty {
            store.tech(.info, "scan", "ignored special items in \(srcPath): \(plan.ignoredSpecial.joined(separator: ", "))")
        }
        try execute(plan, rel: rel, srcPath: srcPath, dstPath: dstPath, recursive: recursive)
    }

    // MARK: - Execution

    private func execute(_ plan: DirPlan, rel: String, srcPath: String, dstPath: String, recursive: Bool) throws {
        var changedHere = false

        for r in plan.caseRenames {
            let childRel = RelPath.join(rel, r.to)
            try perform(childRel) {
                try ops.move(dstPath + "/" + r.from, to: dstPath + "/" + r.to)
                outcome.renamed += 1
                log(.renamed, rel: childRel, message: "\(r.from) foi renomeado para \(r.to) no espelho.")
            }
            changedHere = true
        }

        for pair in plan.replaceNow {
            let childRel = RelPath.join(rel, pair.src.name)
            let ok = try perform(childRel) { try ops.remove(dstPath + "/" + pair.dst.name) }
            guard ok else { continue }
            changedHere = true
            if pair.src.kind == .directory {
                try createDirectory(pair.src, rel: childRel)
            } else {
                try copyItem(pair.src, rel: childRel, isUpdate: true)
            }
        }

        for pair in plan.dirRenames {
            let childRel = RelPath.join(rel, pair.src.name)
            let ok = try perform(childRel) {
                try ops.move(dstPath + "/" + pair.dst.name, to: dstPath + "/" + pair.src.name)
                outcome.renamed += 1
                log(.renamed, rel: childRel, message: "Pasta \(pair.dst.name) foi renomeada para \(pair.src.name) no espelho.")
            }
            changedHere = true
            dirMtimes[childRel] = pair.src.mtimeNs
            if ok { try processDirectory(childRel, recursive: true) }
        }

        for dir in plan.mkdirs {
            changedHere = true
            try createDirectory(dir, rel: RelPath.join(rel, dir.name))
        }

        for entry in plan.copies {
            changedHere = true
            let childRel = RelPath.join(rel, entry.name)
            if entry.kind == .file, entry.size >= Self.bigFileThreshold {
                deferredCopies.append((childRel, entry)) // may turn out to be a move
            } else {
                try copyItem(entry, rel: childRel, isUpdate: false)
            }
        }

        for pair in plan.updates {
            changedHere = true
            try copyItem(pair.src, rel: RelPath.join(rel, pair.src.name), isUpdate: true)
        }

        for pair in plan.modeFixes {
            let childRel = RelPath.join(rel, pair.src.name)
            try perform(childRel) {
                try ops.setMode(dstPath + "/" + pair.src.name, mode: Planner.destinationMode(for: pair.src))
                outcome.metadataFixed += 1
            }
        }

        for (name, failure) in plan.issues { report(RelPath.join(rel, name), failure) }

        if changeTimeTrusted {
            let nowNs = Int64(Date().timeIntervalSince1970 * 1e9)
            for pair in plan.unchangedFiles where Self.isChangeTimeSuspect(src: pair.src, dst: pair.dst, nowNs: nowNs) {
                guard suspects.count < Self.suspectFileBudget, suspectBytes + pair.src.size <= Self.suspectByteBudget else { break }
                suspects.append((RelPath.join(rel, pair.src.name), pair.src, pair.dst))
                suspectBytes += pair.src.size
            }
        }

        for d in plan.deletions { pendingDeletions.append((RelPath.join(rel, d.name), d)) }
        for pair in plan.replaceAfterDeletion {
            let childRel = RelPath.join(rel, pair.src.name)
            pendingDeletions.append((childRel, pair.dst))
            afterDeletionCopies.append((childRel, pair.src))
        }
        if !plan.deletions.isEmpty || !plan.replaceAfterDeletion.isEmpty { changedHere = true }

        if changedHere {
            if let m = dirMtimes[rel] { touchedDirs[rel] = m } else if rel.isEmpty { touchedDirs[rel] = rootMtime() }
        }

        if recursive {
            for pair in plan.existingDirs {
                let childRel = RelPath.join(rel, pair.src.name)
                dirMtimes[childRel] = pair.src.mtimeNs
                try processDirectory(childRel, recursive: true)
            }
        } else {
            for pair in plan.existingDirs { dirMtimes[RelPath.join(rel, pair.src.name)] = pair.src.mtimeNs }
        }
    }

    private func rootMtime() -> Int64 {
        var st = stat()
        return lstat(srcRoot, &st) == 0 ? TreeScanner.timespecNs(st.st_mtimespec) : 0
    }

    private func createDirectory(_ dir: DirEntry, rel: String) throws {
        let ok = try perform(rel) {
            try ops.makeDirectory(dstRoot + "/" + rel, mode: Planner.destinationMode(for: dir))
            outcome.dirsCreated += 1
        }
        guard ok else { return }
        dirMtimes[rel] = dir.mtimeNs
        touchedDirs[rel] = dir.mtimeNs
        try processDirectory(rel, recursive: true)
    }

    private func copyItem(_ entry: DirEntry, rel: String, isUpdate: Bool) throws {
        let src = srcRoot + "/" + rel, dst = dstRoot + "/" + rel
        let name = entry.name
        let started = Date()
        if entry.kind == .symlink {
            try perform(rel) {
                try ops.copySymlink(target: entry.linkTarget ?? "", mtimeNs: entry.mtimeNs, to: dst)
                if isUpdate { outcome.updated += 1 } else { outcome.copied += 1 }
                log(isUpdate ? .updated : .copied, rel: rel, message: "Atalho \(name) foi \(isUpdate ? "atualizado" : "copiado").")
            }
            return
        }
        let large = entry.size >= DestinationOps.largeFileThreshold
        if large {
            log(isUpdate ? .updated : .copied, result: .started, rel: rel, size: entry.size,
                message: "Copiando \(name) (\(ByteCountFormatter.string(fromByteCount: entry.size, countStyle: .file)))…")
        }
        // A big file that keeps changing is not read again on every event: it waits for its scheduled retry
        // (the previous copy stays; the issue stays visible).
        if entry.size >= Self.busyBackoffSize, let known = knownIssues[rel], known.kind == .busy,
           let next = known.nextRetry, next > Date() {
            reported.insert(rel)
            outcome.failures += 1
            return
        }
        ops.progress.beginItem(name, bytes: entry.size)
        do {
            let result = try ops.copyFile(from: src, to: dst)
            ops.progress.endItem(bytes: result.bytes)
            outcome.bytes += result.bytes
            if isUpdate { outcome.updated += 1 } else { outcome.copied += 1 }
            let ms = Int(Date().timeIntervalSince(started) * 1000)
            log(isUpdate ? .updated : .copied, rel: rel, size: result.bytes, durationMs: ms,
                message: "\(name) foi \(isUpdate ? "atualizado" : "copiado").")
            if result.xattrsSkipped { store.tech(.info, "copy", "xattrs not supported for \(dst); data copied") }
            resolveIfKnown(rel)
        } catch let c as OperationCancelled {
            ops.progress.endItem(bytes: 0)
            if large { log(isUpdate ? .updated : .copied, result: .interrupted, rel: rel, size: entry.size, message: "Cópia de \(name) interrompida; a versão anterior foi preservada.") }
            throw Abort.cancelled(c.reason)
        } catch let f as SyncFailure {
            ops.progress.endItem(bytes: 0)
            if f.kind.isGlobal || (f.side == .destination && !DestinationGuard.isRootAlive(ctx)) {
                if large { log(isUpdate ? .updated : .copied, result: .interrupted, rel: rel, size: entry.size, message: "Cópia de \(name) interrompida; a versão anterior foi preservada.") }
                throw Abort.global(f.kind.isGlobal ? f : DestinationGuard.lost(f.detail))
            }
            if large { log(isUpdate ? .updated : .copied, result: .failed, rel: rel, size: entry.size, message: "Cópia de \(name) não concluída: \(f.message)") }
            report(rel, f)
        }
    }

    /// Runs one destination operation with per-item failure isolation.
    /// Returns false if the item failed (and was recorded); rethrows global failures and cancellation.
    @discardableResult
    private func perform(_ rel: String, _ body: () throws -> Void) throws -> Bool {
        try checkCancelled()
        do {
            try body()
            ops.progress.tick()
            resolveIfKnown(rel)
            return true
        } catch let c as OperationCancelled {
            throw Abort.cancelled(c.reason)
        } catch let f as SyncFailure {
            if f.kind.isGlobal { throw Abort.global(f) }
            if f.side == .destination, !DestinationGuard.isRootAlive(ctx) { throw Abort.global(DestinationGuard.lost(f.detail)) }
            report(rel, f)
            return false
        }
    }

    // MARK: - Moves and deletions

    private func runDeferredCopies() throws {
        guard !deferredCopies.isEmpty else { return }
        // Candidates: big files that are about to be deleted somewhere in this folder's mirror.
        var candidates: [Int64: [(rel: String, entry: DirEntry)]] = [:]
        for d in pendingDeletions {
            if d.entry.kind == .file, d.entry.size >= Self.bigFileThreshold {
                candidates[d.entry.size, default: []].append((d.rel, d.entry))
            } else if d.entry.kind == .directory {
                _ = TreeScanner.countFiles(dstRoot + "/" + d.rel, bigFileThreshold: Self.bigFileThreshold, collectBig: { rel, e in
                    candidates[e.size, default: []].append((rel, e))
                }, relativeTo: d.rel, cancel: ops.cancel, progress: ops.progress)
            }
        }
        var consumed = Set<String>()
        for item in deferredCopies {
            try checkCancelled()
            let matches = (candidates[item.entry.size] ?? []).filter {
                !consumed.contains($0.rel) && Planner.sameContent(item.entry, $0.entry, caps: ctx.caps)
            }
            let competing = deferredCopies.filter { $0.entry.size == item.entry.size && Planner.sameContent($0.entry, item.entry, caps: ctx.caps) }
            if matches.count == 1, competing.count == 1,
               try sameBytes(srcRoot + "/" + item.rel, dstRoot + "/" + matches[0].rel) {
                let from = matches[0]
                let moved = try perform(item.rel) {
                    try ops.move(dstRoot + "/" + from.rel, to: dstRoot + "/" + item.rel)
                    outcome.moved += 1
                    log(.moved, rel: item.rel, size: item.entry.size,
                        message: "\(item.entry.name) foi movido para \(RelPath.parent(item.rel).isEmpty ? "a raiz da pasta" : RelPath.parent(item.rel)) no espelho.")
                }
                if moved {
                    consumed.insert(from.rel)
                    touchedDirs[RelPath.parent(item.rel)] = dirMtimes[RelPath.parent(item.rel)] ?? touchedDirs[RelPath.parent(item.rel)]
                    continue
                }
            }
            try copyItem(item.entry, rel: item.rel, isUpdate: false)
        }
        // A deleted file that was moved is no longer a deletion.
        pendingDeletions.removeAll { $0.entry.kind != .directory && consumed.contains($0.rel) }
    }

    /// Content comparison (SHA-256) before reusing an existing copy for a move. Size and date alone can coincide.
    private func sameBytes(_ src: String, _ dst: String) throws -> Bool {
        do {
            guard let a = try IntegrityAuditor.sha256(src, cancel: ops.cancel, progress: ops.progress),
                  let b = try IntegrityAuditor.sha256(dst, cancel: ops.cancel, progress: ops.progress) else { return false }
            return a == b
        } catch let c as OperationCancelled {
            throw Abort.cancelled(c.reason)
        }
    }

    /// Same size and date, but the source changed after its copy was written: compare the content.
    /// Equal → the copy is stamped (its ctime advances) so it is not checked again; different → recopied.
    private func runSuspectChecks() throws {
        guard !suspects.isEmpty else { return }
        var differing = 0
        for s in suspects {
            try checkCancelled()
            let srcPath = srcRoot + "/" + s.rel, dstPath = dstRoot + "/" + s.rel
            let same: Bool
            do {
                guard let a = try IntegrityAuditor.sha256(srcPath, cancel: ops.cancel, progress: ops.progress),
                      let b = try IntegrityAuditor.sha256(dstPath, cancel: ops.cancel, progress: ops.progress) else { continue }
                same = a == b
            } catch let c as OperationCancelled {
                throw Abort.cancelled(c.reason)
            }
            if same {
                ops.setModificationTime(dstPath, mtimeNs: s.dst.mtimeNs)
            } else {
                differing += 1
                store.tech(.warning, "sync", "\(folder.displayName)/\(s.rel): content changed with the same size and date (detected by change time)")
                try copyItem(s.src, rel: s.rel, isUpdate: true)
            }
        }
        store.tech(.info, "sync", "change-time check: \(suspects.count) file(s), \(differing) differed")
    }

    private func runDeletions() throws {
        guard !pendingDeletions.isEmpty else {
            try runAfterDeletionCopies()
            return
        }
        // Impact of the deletions, in files.
        var counts: [Int] = []
        var total = 0
        for d in pendingDeletions {
            try checkCancelled()
            let n = d.entry.kind == .directory
                ? TreeScanner.countFiles(dstRoot + "/" + d.rel, bigFileThreshold: .max, collectBig: { _, _ in }, relativeTo: d.rel,
                                         cancel: ops.cancel, progress: ops.progress)
                : 1
            counts.append(n)
            total += n
        }
        // Size of the mirror as seen by this job, including the files inside the directories to delete
        // (they are part of the mirror). Never depends on the local history alone, which may be lost.
        let insideDeletedDirs = zip(pendingDeletions, counts).reduce(0) { $0 + ($1.0.entry.kind == .directory ? $1.1 : 0) }
        let mirrorCount = max(mirrorFiles + insideDeletedDirs, store.stats(folderID: folder.id).fileCount)
        if total > approvedDeletions, policy.requiresConfirmation(deleting: total, mirrorFileCount: mirrorCount) {
            outcome.heldDeletion = HeldDeletion(folderID: folder.id, count: total,
                                                examples: Array(pendingDeletions.prefix(5).map(\.rel)))
            log(.deletionHeld, result: .info, rel: nil,
                message: "\(total) itens deixariam de existir no espelho de \(folder.displayName). As exclusões aguardam sua confirmação.")
            store.tech(.warning, "safety", "mass deletion held: \(total) files of \(mirrorCount) in \(folder.displayName)")
            return
        }
        for (i, d) in pendingDeletions.enumerated() {
            let path = dstRoot + "/" + d.rel
            try perform(d.rel) {
                try ops.remove(path)
                outcome.deleted += counts[i]
                if d.entry.kind == .directory {
                    log(.dirDeleted, rel: d.rel, message: "Pasta \(d.entry.name) foi excluída do espelho (\(counts[i]) arquivo\(counts[i] == 1 ? "" : "s")).")
                } else {
                    log(.deleted, rel: d.rel, size: d.entry.size, message: "\(d.entry.name) foi excluído do espelho.")
                }
            }
            touchedDirs[RelPath.parent(d.rel)] = dirMtimes[RelPath.parent(d.rel)] ?? touchedDirs[RelPath.parent(d.rel)]
        }
        try runAfterDeletionCopies()
    }

    private func runAfterDeletionCopies() throws {
        for item in afterDeletionCopies {
            var st = stat()
            guard lstat(dstRoot + "/" + item.rel, &st) != 0 else { continue } // deletion failed or was held
            if item.entry.kind == .directory { try createDirectory(item.entry, rel: item.rel) }
            else { try copyItem(item.entry, rel: item.rel, isUpdate: true) }
        }
    }

    private func restoreDirectoryDates() {
        // Deepest first, so that setting a child's date does not change its parent afterwards.
        for (rel, mtime) in touchedDirs.sorted(by: { $0.key.count > $1.key.count }) where mtime > 0 {
            if let ownership = ctx.rootOwnership, rel.isEmpty || ownership.isTopLevel(dstRoot + "/" + rel) { continue }
            ops.setModificationTime(rel.isEmpty ? dstRoot : dstRoot + "/" + rel, mtimeNs: mtime)
        }
    }

    // MARK: - Issues and logging

    private func checkCancelled() throws {
        if let r = ops.cancel.reason { throw Abort.cancelled(r) }
    }

    private func report(_ rel: String, _ failure: SyncFailure) {
        guard failure.kind != .sourceVanished else {
            store.tech(.debug, "sync", "vanished during sync: \(rel)")
            return
        }
        outcome.failures += 1
        reported.insert(rel)
        let (change, issue) = store.upsertIssue(folderID: folder.id, relativePath: rel, failure: failure)
        knownIssues[rel] = issue
        store.tech(failure.kind == .busy ? .info : .warning, "sync", "\(folder.displayName)/\(rel): \(failure)")
        if change != .repeated {
            outcome.newIssues.append(issue)
            log(failure.kind == .busy || failure.kind == .notMaterialized ? .waiting : .failed,
                result: failure.kind == .busy || failure.kind == .notMaterialized ? .info : .failed,
                rel: rel, message: "\(RelPath.name(rel)): \(failure.message)", attempts: issue.attempts)
        }
    }

    private func resolveIfKnown(_ rel: String) {
        guard knownIssues[rel] != nil, !reported.contains(rel) else { return }
        knownIssues[rel] = nil
        if let issue = store.resolveIssue(folderID: folder.id, relativePath: rel) { logResolved(issue) }
    }

    private func logResolved(_ issue: Issue) {
        outcome.resolvedIssues += 1
        log(.issueResolved, result: .completed, rel: issue.relativePath,
            message: "\(RelPath.name(issue.relativePath).isEmpty ? folder.displayName : RelPath.name(issue.relativePath)) foi sincronizado\(issue.attempts > 1 ? " após \(issue.attempts) tentativas" : "").",
            attempts: issue.attempts)
    }

    private func log(_ kind: ActivityKind, result: ActivityResult = .completed, rel: String?, size: Int64? = nil,
                     durationMs: Int? = nil, message: String, attempts: Int? = nil) {
        store.record(ActivityEntry(kind: kind, result: result, folderID: folder.id, folderName: folder.displayName,
                                   fileName: rel.map(RelPath.name), relativePath: rel,
                                   sourcePath: rel.map { $0.isEmpty ? srcRoot : srcRoot + "/" + $0 },
                                   destinationPath: rel.map { $0.isEmpty ? dstRoot : dstRoot + "/" + $0 },
                                   size: size, message: message, attempts: attempts, durationMs: durationMs))
    }
}
