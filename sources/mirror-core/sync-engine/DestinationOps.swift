import Foundation

/// Thrown when an operation stops because the job was cancelled.
public struct OperationCancelled: Error, Sendable { public let reason: CancellationToken.Reason }

/// All writes to the destination. Paths are absolute but every call verifies, through
/// `DestinationGuard`, that they lie inside the validated managed root.
/// Nothing here ever receives a source path for writing.
public struct DestinationOps: Sendable {
    public let ctx: DestinationContext
    public let progress: JobProgress
    public let cancel: CancellationToken

    /// Files at least this big get `F_NOCACHE` (do not pollute the page cache) and a "started" log line.
    public static let largeFileThreshold: Int64 = 64 << 20
    /// A file modified less than this long ago is considered still being written.
    public static let settleInterval: TimeInterval = 2
    /// During a copy the source is re-checked after every this many bytes; a change stops the copy early.
    public static let sourceRecheckBytes: Int64 = 64 << 20

    public init(ctx: DestinationContext, progress: JobProgress, cancel: CancellationToken) {
        self.ctx = ctx
        self.progress = progress
        self.cancel = cancel
    }

    public struct CopyResult: Sendable { public var bytes: Int64; public var xattrsSkipped: Bool }

    // MARK: Files

    /// Copies a regular file through a temporary file on the destination and an atomic rename.
    /// The previous destination copy (if any) is replaced only after the new copy is complete, confirmed on
    /// the medium, and shown to be a consistent image of the source:
    /// - the source was not modified in the `settleInterval` before the copy started;
    /// - size, modification time, status-change time (`ctime`, which no program can set back) and inode are
    ///   the same before and after the copy, and the path still names the same file.
    /// Otherwise the temporary file is discarded, the previous copy stays, and the file is reported as busy.
    public func copyFile(from srcPath: String, to dstPath: String, now: Date = Date()) throws -> CopyResult {
        let sfd = open(srcPath, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard sfd >= 0 else {
            if errno == ELOOP { throw SyncFailure(.sourceVanished, side: .source, errno: ELOOP, detail: "became a symlink: \(srcPath)") }
            throw SyncFailure.current(side: .source, "open \(srcPath)")
        }
        defer { close(sfd) }

        var st0 = stat()
        guard fstat(sfd, &st0) == 0 else { throw SyncFailure.current(side: .source, "fstat \(srcPath)") }
        guard (st0.st_mode & S_IFMT) == S_IFREG else { throw SyncFailure(.sourceVanished, side: .source, detail: "no longer a regular file: \(srcPath)") }
        if st0.st_flags & DirEntry.datalessFlag != 0 { throw SyncFailure(.notMaterialized, side: .source, detail: "dataless \(srcPath)") }
        let mtime0 = TreeScanner.timespecNs(st0.st_mtimespec)
        let ctime0 = TreeScanner.timespecNs(st0.st_ctimespec)
        let age = now.timeIntervalSince1970 - Double(mtime0) / 1e9
        if age >= 0 && age < Self.settleInterval {
            // Not read at all yet (cheap to check again): retry as soon as it is old enough, never later.
            throw SyncFailure(.busy, side: .source, detail: "modified \(String(format: "%.1f", age))s ago: \(srcPath)",
                              retryAfter: Self.settleInterval - age + 1)
        }
        if let max = ctx.caps.maxFileSize, Int64(st0.st_size) > max {
            throw SyncFailure(.incompatible, side: .destination, errno: EFBIG, detail: "too large for \(ctx.caps.type)",
                              userMessage: "O arquivo é maior que 4 GB e o formato do dispositivo (FAT32) não aceita arquivos desse tamanho.")
        }

        try DestinationGuard.verifyDirectory(ctx.temporaryDirectory, ctx)
        try DestinationGuard.verifyDirectory((dstPath as NSString).deletingLastPathComponent, ctx)
        // Do not start a copy that cannot fit (keeps a small margin for file-system metadata).
        var fs = statfs()
        if statfs(ctx.temporaryDirectory, &fs) == 0 {
            let free = Int64(fs.f_bavail) * Int64(fs.f_bsize)
            if free < Int64(st0.st_size) + (16 << 20) {
                throw SyncFailure(.destinationFull, side: .destination, errno: ENOSPC, detail: "needs \(st0.st_size), free \(free)")
            }
        }
        let tmp = ctx.temporaryDirectory + "/" + UUID().uuidString + ".partial"
        let dfd = open(tmp, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard dfd >= 0 else { throw SyncFailure.current(side: .destination, "create temp \(tmp)") }
        var dfdOpen = true
        var renamed = false
        defer {
            if dfdOpen { close(dfd) }
            if !renamed { unlink(tmp) }
        }

        let size = Int64(st0.st_size)
        if size >= Self.largeFileThreshold {
            _ = fcntl(sfd, F_NOCACHE, 1)
            _ = fcntl(dfd, F_NOCACHE, 1)
        }

        var xattrsSkipped = false
        try FaultInjection.check(ctx, .copyData, dstPath)
        let watch = SourceWatch(fd: sfd, size: Int64(st0.st_size), mtimeNs: mtime0, ctimeNs: ctime0)
        let changed = SyncFailure(.busy, side: .source, detail: "changed during copy: \(srcPath)",
                                  userMessage: "O arquivo foi alterado durante a cópia. Uma nova tentativa será feita.")
        var rc = runCopy(sfd, dfd, flags: copyfile_flags_t(COPYFILE_DATA | COPYFILE_XATTR), watch: watch)
        if rc.result != 0, watch.changed { throw changed }
        if rc.result != 0, let reason = cancel.reason { throw OperationCancelled(reason: reason) }
        if rc.result != 0, rc.errno == ENOTSUP || rc.errno == EINVAL || rc.errno == EPERM {
            // Extended attributes not accepted by this file system: copy the data alone.
            guard ftruncate(dfd, 0) == 0, lseek(dfd, 0, SEEK_SET) == 0, lseek(sfd, 0, SEEK_SET) == 0 else {
                throw SyncFailure.current(side: .destination, "reset temp \(tmp)")
            }
            xattrsSkipped = true
            rc = runCopy(sfd, dfd, flags: copyfile_flags_t(COPYFILE_DATA), watch: watch)
        }
        if rc.result != 0, watch.changed { throw changed }
        if rc.result != 0 {
            if let reason = cancel.reason { throw OperationCancelled(reason: reason) }
            let side: FailureSide = [ENOSPC, EDQUOT, EROFS, EFBIG, ENXIO, ENODEV].contains(rc.errno) ? .destination
                : (rc.errno == EIO && !DestinationGuard.isRootAlive(ctx)) ? .destination : .source
            if !DestinationGuard.isRootAlive(ctx) { throw DestinationGuard.lost("copy failed and root is gone") }
            throw SyncFailure.from(errno: rc.errno, side: side, detail: "fcopyfile \(srcPath) -> \(tmp)")
        }

        if ctx.caps.supportsPermissions { _ = fchmod(dfd, mode_t(Planner.destinationMode(for: DirEntry(name: "", kind: .file, mode: UInt16(st0.st_mode & 0o7777))))) }
        var times = [st0.st_atimespec, st0.st_mtimespec]
        if futimens(dfd, &times) != 0 { throw SyncFailure.current(side: .destination, "futimens \(tmp)") }
        try FaultInjection.check(ctx, .durability, dstPath)
        // The data must be on the medium before the rename makes it visible. If this cannot be
        // confirmed, the copy is not installed (the previous copy stays).
        if !Self.makeDurable(dfd, caps: ctx.caps) {
            let code = errno
            if !DestinationGuard.isRootAlive(ctx) { throw DestinationGuard.lost("flush failed and root is gone") }
            throw SyncFailure(.ioError, side: .destination, errno: code == 0 ? EIO : code, detail: "write confirmation failed for \(tmp)")
        }

        var dst = stat()
        guard fstat(dfd, &dst) == 0 else { throw SyncFailure.current(side: .destination, "fstat temp") }
        guard Int64(dst.st_size) == size else {
            throw SyncFailure(.transient, side: .destination, detail: "size mismatch after copy: \(dst.st_size) != \(size)")
        }
        close(dfd); dfdOpen = false

        // Did the source change while we were copying it?
        var st1 = stat()
        guard fstat(sfd, &st1) == 0 else { throw SyncFailure.current(side: .source, "fstat after copy") }
        if !watch.unchanged(st1) { throw changed }
        // Is it still the same file at the same path (not renamed or replaced meanwhile)?
        var stPath = stat()
        guard lstat(srcPath, &stPath) == 0, stPath.st_ino == st0.st_ino, stPath.st_dev == st0.st_dev else {
            throw SyncFailure(.sourceVanished, side: .source, detail: "renamed or replaced during copy: \(srcPath)")
        }

        try cancelCheck()
        try FaultInjection.check(ctx, .install, dstPath)
        try install(tmp, at: dstPath)
        renamed = true
        return CopyResult(bytes: size, xattrsSkipped: xattrsSkipped)
    }

    /// Copies a symbolic link (the link itself, never its target).
    public func copySymlink(target: String, mtimeNs: Int64, to dstPath: String) throws {
        try DestinationGuard.verifyDirectory(ctx.temporaryDirectory, ctx)
        try DestinationGuard.verifyDirectory((dstPath as NSString).deletingLastPathComponent, ctx)
        let tmp = ctx.temporaryDirectory + "/" + UUID().uuidString + ".link"
        guard symlink(target, tmp) == 0 else {
            if errno == ENOTSUP || errno == EPERM {
                throw SyncFailure(.incompatible, side: .destination, errno: errno, detail: "symlink unsupported",
                                  userMessage: "O formato do dispositivo não aceita atalhos (links simbólicos).")
            }
            throw SyncFailure.current(side: .destination, "symlink \(tmp)")
        }
        var ok = false
        defer { if !ok { unlink(tmp) } }
        let ts = timespec(tv_sec: Int(mtimeNs / 1_000_000_000), tv_nsec: Int(mtimeNs % 1_000_000_000))
        var times = [ts, ts]
        _ = utimensat(AT_FDCWD, tmp, &times, AT_SYMLINK_NOFOLLOW)
        try install(tmp, at: dstPath)
        ok = true
    }

    /// Atomically moves a fully written temporary item into place.
    private func install(_ tmp: String, at dstPath: String) throws {
        // Identity right before the rename (it may replace an existing copy). `st_dev` alone is not enough:
        // another disk plugged into the same port can get the same device number and mount path. After this
        // check the rename is bound to this device: a temporary file on another one fails with EXDEV.
        try DestinationGuard.verifyIdentity(ctx)
        if let ownership = ctx.rootOwnership { try ownership.verifyPath(dstPath, allowMissing: true) }
        try DestinationGuard.verifyDirectory((dstPath as NSString).deletingLastPathComponent, ctx)
        if let ownership = ctx.rootOwnership, ownership.isTopLevel(dstPath) {
            try ownership.install(tmp, to: dstPath)
            return
        }
        var existing = stat()
        if lstat(dstPath, &existing) == 0 {
            guard existing.st_dev == ctx.deviceID else { throw DestinationGuard.guardFailure("replace target on other device") }
            if (existing.st_mode & S_IFMT) == S_IFDIR {
                throw SyncFailure(.transient, side: .destination, errno: EISDIR, detail: "directory in the way at \(dstPath)")
            }
        }
        if rename(tmp, dstPath) != 0 {
            let code = errno
            if code == EPERM || code == EACCES {
                // A locked (uchg) copy on the destination: unlock it, it belongs to the mirror.
                _ = lchflags(dstPath, 0)
                if rename(tmp, dstPath) == 0 { return }
            }
            throw SyncFailure.from(errno: code, side: .destination, detail: "rename into \(dstPath)")
        }
    }

    /// Formats without journaling (exFAT, FAT) give no ordering guarantee to a barrier: use a full flush there.
    static func usesFullFlush(_ caps: FileSystemCapabilities) -> Bool { caps.type == "exfat" || caps.type == "msdos" }

    /// Returns false if the write could not be confirmed.
    static func makeDurable(_ fd: Int32, caps: FileSystemCapabilities) -> Bool {
        if !usesFullFlush(caps), fcntl(fd, F_BARRIERFSYNC) == 0 { return true }
        if fcntl(fd, F_FULLFSYNC) == 0 { return true }
        // F_FULLFSYNC is unsupported on some file systems: plain fsync is the best that exists there.
        return errno == ENOTSUP || errno == ENOTTY ? fsync(fd) == 0 : false
    }

    private func runCopy(_ sfd: Int32, _ dfd: Int32, flags: copyfile_flags_t, watch: SourceWatch) -> (result: Int32, errno: Int32) {
        guard let state = copyfile_state_alloc() else { return (-1, ENOMEM) }
        defer { copyfile_state_free(state) }
        let box = Unmanaged.passRetained(CopyCallbackBox(progress: progress, cancel: cancel, watch: watch))
        defer { box.release() }
        let callback: copyfile_callback_t = { what, stage, state, _, _, ctx in
            guard let ctx else { return Int32(COPYFILE_CONTINUE) }
            let box = Unmanaged<CopyCallbackBox>.fromOpaque(ctx).takeUnretainedValue()
            if box.cancel.isCancelled { return Int32(COPYFILE_QUIT) }
            if what == Int32(COPYFILE_COPY_DATA), stage == Int32(COPYFILE_PROGRESS), let state {
                var copied: off_t = 0
                if copyfile_state_get(state, UInt32(COPYFILE_STATE_COPIED), &copied) == 0 {
                    box.progress.itemProgress(copied: Int64(copied))
                    // A source that changes in the middle of a long copy is not copied to the end for nothing.
                    if !box.watch.stillUnchanged(after: Int64(copied)) { return Int32(COPYFILE_QUIT) }
                }
            }
            return Int32(COPYFILE_CONTINUE)
        }
        copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CB), unsafeBitCast(callback, to: UnsafeRawPointer.self))
        copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CTX), box.toOpaque())
        let r = fcopyfile(sfd, dfd, state, flags)
        return (r, r == 0 ? 0 : errno)
    }

    // MARK: Directories and other operations

    /// Creates one directory level. Idempotent.
    public func makeDirectory(_ path: String, mode: UInt16) throws {
        try FaultInjection.check(ctx, .makeDirectory, path)
        if let ownership = ctx.rootOwnership { try ownership.verifyPath(path, allowMissing: true) }
        try DestinationGuard.verifyDirectory((path as NSString).deletingLastPathComponent, ctx)
        let m = ctx.caps.supportsPermissions ? mode_t(mode) : 0o755
        if let ownership = ctx.rootOwnership, ownership.isTopLevel(path) {
            try ownership.createDirectory(path, mode: m)
            return
        }
        if mkdir(path, m) != 0 {
            let code = errno
            var st = stat()
            if code == EEXIST, lstat(path, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR { return }
            throw SyncFailure.from(errno: code, side: .destination, detail: "mkdir \(path)")
        }
        if ctx.caps.supportsPermissions { _ = chmod(path, m) } // mkdir applies the umask
    }

    /// Removes a file, link or whole directory tree on the destination. Never follows links:
    /// directories are opened with O_NOFOLLOW and children removed relative to the directory descriptor.
    public func remove(_ path: String) throws {
        var st = stat()
        // Already gone (e.g. deleted by hand on the device): the deletion is done.
        if lstat(path, &st) != 0 && errno == ENOENT {
            try DestinationGuard.verifyDirectory((path as NSString).deletingLastPathComponent, ctx)
            return
        }
        try FaultInjection.check(ctx, .remove, path)
        // Identity right before deleting (see `install`). Directory contents are then removed through
        // descriptors opened on this device.
        try DestinationGuard.verifyIdentity(ctx)
        try DestinationGuard.verifyItem(path, ctx)
        guard lstat(path, &st) == 0 else { throw SyncFailure.current(side: .destination, "lstat \(path)") }
        if (st.st_mode & S_IFMT) == S_IFDIR {
            let fd = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard fd >= 0 else { throw SyncFailure.current(side: .destination, "open dir \(path)") }
            defer { close(fd) }
            try Self.removeContents(dirFD: fd, path: path, deviceID: ctx.deviceID, progress: progress, cancel: cancel)
            if rmdir(path) != 0 {
                let code = errno
                _ = lchflags(path, 0)
                if rmdir(path) != 0 { throw SyncFailure.from(errno: code, side: .destination, detail: "rmdir \(path)") }
            }
        } else if unlink(path) != 0 {
            let code = errno
            _ = lchflags(path, 0)
            if unlink(path) != 0 { throw SyncFailure.from(errno: code, side: .destination, detail: "unlink \(path)") }
        }
        if let ownership = ctx.rootOwnership { try ownership.removed(path) }
    }

    private static func removeContents(dirFD: Int32, path: String, deviceID: Int32, progress: JobProgress, cancel: CancellationToken) throws {
        var dst = stat()
        guard fstat(dirFD, &dst) == 0, dst.st_dev == deviceID else { throw DestinationGuard.guardFailure("remove: other device at \(path)") }
        // Make sure we can delete entries even if the mirrored directory was read-only.
        _ = fchflags(dirFD, 0)
        _ = fchmod(dirFD, (dst.st_mode & 0o7777) | 0o700)
        let listFD = dup(dirFD)
        guard listFD >= 0, let dir = fdopendir(listFD) else { throw SyncFailure.current(side: .destination, "fdopendir \(path)") }
        var names: [String] = []
        while let ent = readdir(dir) {
            let len = Int(ent.pointee.d_namlen)
            let name = withUnsafeBytes(of: &ent.pointee.d_name) { String(decoding: $0.bindMemory(to: UInt8.self).prefix(len), as: UTF8.self) }
            if name != "." && name != ".." { names.append(name) }
        }
        closedir(dir)
        for name in names {
            if let r = cancel.reason { throw OperationCancelled(reason: r) }
            progress.tick()
            var st = stat()
            guard fstatat(dirFD, name, &st, AT_SYMLINK_NOFOLLOW) == 0 else { continue }
            if (st.st_mode & S_IFMT) == S_IFDIR {
                let cfd = openat(dirFD, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                guard cfd >= 0 else { throw SyncFailure.current(side: .destination, "openat \(path)/\(name)") }
                do { try removeContents(dirFD: cfd, path: path + "/" + name, deviceID: deviceID, progress: progress, cancel: cancel) } catch { close(cfd); throw error }
                _ = fchflags(cfd, 0)
                close(cfd)
                if unlinkat(dirFD, name, AT_REMOVEDIR) != 0 { throw SyncFailure.current(side: .destination, "rmdir \(path)/\(name)") }
            } else if unlinkat(dirFD, name, 0) != 0 {
                let code = errno
                _ = lchflags(path + "/" + name, 0)
                if unlinkat(dirFD, name, 0) != 0 { throw SyncFailure.from(errno: code, side: .destination, detail: "unlink \(path)/\(name)") }
            }
        }
    }

    /// Renames an item inside the managed root.
    public func move(_ from: String, to: String) throws {
        try FaultInjection.check(ctx, .move, to)
        try DestinationGuard.verifyIdentity(ctx)
        try DestinationGuard.verifyItem(from, ctx)
        if let ownership = ctx.rootOwnership { try ownership.verifyPath(to, allowMissing: true) }
        try DestinationGuard.verifyDirectory((to as NSString).deletingLastPathComponent, ctx)
        if let ownership = ctx.rootOwnership {
            let topTarget = ownership.isTopLevel(to)
            if topTarget {
                try ownership.verifyPath(from)
                try ownership.install(from, to: to)
                if !ownership.isTopLevel(from) || RootOwnership.key((from as NSString).lastPathComponent) != RootOwnership.key((to as NSString).lastPathComponent) { try ownership.removed(from) }
                return
            }
        }
        if rename(from, to) != 0 {
            let code = errno
            if code == EPERM || code == EACCES {
                _ = lchflags(from, 0)
                if rename(from, to) == 0 { return }
            }
            throw SyncFailure.from(errno: code, side: .destination, detail: "rename \(from) -> \(to)")
        }
        if let ownership = ctx.rootOwnership { try ownership.removed(from) }
    }

    public func setMode(_ path: String, mode: UInt16) throws {
        guard ctx.caps.supportsPermissions else { return }
        try DestinationGuard.verifyItem(path, ctx)
        if chmod(path, mode_t(mode)) != 0 { throw SyncFailure.current(side: .destination, "chmod \(path)") }
    }

    @discardableResult
    public func setModificationTime(_ path: String, mtimeNs: Int64) -> Bool {
        guard (try? DestinationGuard.verifyItem(path, ctx)) != nil else { return false }
        let ts = timespec(tv_sec: Int(mtimeNs / 1_000_000_000), tv_nsec: Int(mtimeNs % 1_000_000_000))
        var times = [ts, ts]
        return utimensat(AT_FDCWD, path, &times, AT_SYMLINK_NOFOLLOW) == 0
    }

    /// Flushes the device's write cache so that everything written so far survives power loss.
    public func flushDevice() {
        let fd = open(ctx.rootPath, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard fd >= 0 else { return }
        if fcntl(fd, F_FULLFSYNC) != 0 { _ = fsync(fd) }
        close(fd)
    }

    /// Removes leftovers of interrupted transfers. Only touches our own temp directory.
    public static func cleanTemporaryFiles(_ ctx: DestinationContext) -> Int {
        guard (try? DestinationGuard.verifyDirectory(ctx.temporaryDirectory, ctx)) != nil,
              let listing = try? TreeScanner.list(ctx.temporaryDirectory, side: .destination) else { return 0 }
        var removed = 0
        for e in listing.entries where e.name.hasSuffix(".partial") || e.name.hasSuffix(".link") {
            if unlink(ctx.temporaryDirectory + "/" + e.name) == 0 { removed += 1 }
        }
        // Interrupted reuse of a previous copy (clone not yet moved into place): a directory of our own.
        let clones = listing.entries.filter { $0.name.hasSuffix(".clone") && $0.kind == .directory }
        if !clones.isEmpty {
            let fd = open(ctx.temporaryDirectory, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            if fd >= 0 {
                defer { close(fd) }
                for e in clones where (try? removeTree(parentFD: fd, name: e.name, path: ctx.temporaryDirectory, ctx: ctx)) != nil { removed += 1 }
            }
        }
        return removed
    }

    /// Removes a directory tree below an already opened (and verified) directory, without following links.
    static func removeTree(parentFD: Int32, name: String, path: String, ctx: DestinationContext) throws {
        let cfd = openat(parentFD, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard cfd >= 0 else { throw SyncFailure.current(side: .destination, "openat \(path)/\(name)") }
        defer { close(cfd) }
        try removeContents(dirFD: cfd, path: path + "/" + name, deviceID: ctx.deviceID, progress: JobProgress(), cancel: CancellationToken())
        if unlinkat(parentFD, name, AT_REMOVEDIR) != 0 { throw SyncFailure.current(side: .destination, "rmdir \(path)/\(name)") }
    }

    /// Reuses a previous copy on the same APFS device for a folder's new destination: the old copy is cloned
    /// (no data written, it stays untouched) into the temporary area and then moved, atomically and without
    /// replacing anything, to the new place. Returns the new directory's stamp, or nil (the ordinary copy
    /// then starts from the Mac).
    public static func clonePreviousCopy(_ ctx: DestinationContext, from old: String, to folder: FolderMapping) -> String? {
        guard ctx.caps.type == "apfs",
              (try? DestinationGuard.verifyIdentity(ctx)) != nil,
              (try? DestinationGuard.verifyDirectory(ctx.temporaryDirectory, ctx)) != nil,
              case .ready(let source)? = try? ManagedFolder.locate(ctx, path: old),
              case .missing(let parent, let name)? = try? ManagedFolder.locate(ctx, folder) else { return nil }
        let tmpName = UUID().uuidString + ".clone"
        let tmp = ctx.temporaryDirectory + "/" + tmpName
        guard clonefile(source, tmp, UInt32(CLONE_NOFOLLOW)) == 0 else { return nil }
        let tfd = open(ctx.temporaryDirectory, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        let pfd = open(parent, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        defer { if tfd >= 0 { close(tfd) }; if pfd >= 0 { close(pfd) } }
        var st = stat()
        guard tfd >= 0, pfd >= 0, fstat(pfd, &st) == 0, st.st_dev == ctx.deviceID,
              renameatx_np(tfd, tmpName, pfd, name, UInt32(RENAME_EXCL)) == 0 else {
            if tfd >= 0 { try? removeTree(parentFD: tfd, name: tmpName, path: ctx.temporaryDirectory, ctx: ctx) }
            return nil
        }
        return DestinationGuard.stamp(parent + "/" + name)
    }

    func cancelCheck() throws {
        if let r = cancel.reason { throw OperationCancelled(reason: r) }
    }
}

private final class CopyCallbackBox {
    let progress: JobProgress
    let cancel: CancellationToken
    let watch: SourceWatch
    init(progress: JobProgress, cancel: CancellationToken, watch: SourceWatch) {
        self.progress = progress
        self.cancel = cancel
        self.watch = watch
    }
}

/// The source's identity and state when a copy started. Used during and after the copy.
final class SourceWatch: @unchecked Sendable {
    let fd: Int32
    let size: Int64
    let mtimeNs: Int64
    let ctimeNs: Int64
    private(set) var changed = false
    private var checkedAt: Int64 = 0

    init(fd: Int32, size: Int64, mtimeNs: Int64, ctimeNs: Int64) {
        self.fd = fd
        self.size = size
        self.mtimeNs = mtimeNs
        self.ctimeNs = ctimeNs
    }

    func unchanged(_ st: stat) -> Bool {
        let same = Int64(st.st_size) == size && TreeScanner.timespecNs(st.st_mtimespec) == mtimeNs
            && TreeScanner.timespecNs(st.st_ctimespec) == ctimeNs
        if !same { changed = true }
        return same
    }

    /// Re-checks the source every `sourceRecheckBytes` copied (called from the copy callback, same thread).
    func stillUnchanged(after copied: Int64) -> Bool {
        guard copied - checkedAt >= DestinationOps.sourceRecheckBytes else { return true }
        checkedAt = copied
        var st = stat()
        guard fstat(fd, &st) == 0 else { return true } // decided by the final check
        return unchanged(st)
    }
}
