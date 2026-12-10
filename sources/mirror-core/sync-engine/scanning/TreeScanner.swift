import Foundation

public enum EntryKind: UInt8, Sendable, Hashable {
    case file, directory, symlink, other
}

/// One directory entry, read with lstat (links are never followed).
public struct DirEntry: Sendable, Hashable {
    public var name: String
    public var kind: EntryKind
    public var size: Int64
    /// Modification time in nanoseconds since 1970.
    public var mtimeNs: Int64
    public var mode: UInt16
    public var flags: UInt32
    public var inode: UInt64
    /// Target of a symbolic link.
    public var linkTarget: String?
    /// `st_dev` of the item (0 = unknown). A directory on another device than its parent is a mount point.
    public var device: Int32
    /// Status-change time (`ctime`) in nanoseconds: updated by the system on every write or metadata change
    /// and never settable by programs. 0 = unknown.
    public var ctimeNs: Int64

    public init(name: String, kind: EntryKind, size: Int64 = 0, mtimeNs: Int64 = 0, mode: UInt16 = 0o644,
                flags: UInt32 = 0, inode: UInt64 = 0, linkTarget: String? = nil, device: Int32 = 0, ctimeNs: Int64 = 0) {
        self.name = name
        self.kind = kind
        self.size = size
        self.mtimeNs = mtimeNs
        self.mode = mode
        self.flags = flags
        self.inode = inode
        self.linkTarget = linkTarget
        self.device = device
        self.ctimeNs = ctimeNs
    }

    /// `SF_DATALESS` from <sys/stat.h>: content lives in the cloud, not on this Mac.
    public static let datalessFlag: UInt32 = 0x4000_0000
    public var isDataless: Bool { flags & Self.datalessFlag != 0 }
}

/// Result of listing one directory.
public struct DirListing: Sendable {
    public var entries: [DirEntry]
    /// False if some entries could not be read. Deletions must not be derived from an incomplete listing.
    public var complete: Bool
    /// Names that could not be represented or stat'ed, with the failure.
    public var unreadable: [(name: String, failure: SyncFailure)]
    /// `st_dev` of the listed directory (0 = unknown).
    public var device: Int32

    public init(entries: [DirEntry], complete: Bool = true, unreadable: [(name: String, failure: SyncFailure)] = [], device: Int32 = 0) {
        self.entries = entries
        self.complete = complete
        self.unreadable = unreadable
        self.device = device
    }
}

public enum TreeScanner {
    public static func timespecNs(_ t: timespec) -> Int64 { Int64(t.tv_sec) * 1_000_000_000 + Int64(t.tv_nsec) }

    /// Lists a directory without following symbolic links (the directory itself must not be a link).
    public static func list(_ path: String, side: FailureSide) throws(SyncFailure) -> DirListing {
        let fd = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw SyncFailure.current(side: side, "opendir \(path)") }
        guard let dir = fdopendir(fd) else {
            let f = SyncFailure.current(side: side, "fdopendir \(path)")
            close(fd)
            throw f
        }
        defer { closedir(dir) }
        var dirSt = stat()
        let dirDevice: Int32 = fstat(dirfd(dir), &dirSt) == 0 ? Int32(dirSt.st_dev) : 0

        var entries: [DirEntry] = []
        var unreadable: [(String, SyncFailure)] = []
        var complete = true
        while true {
            errno = 0
            guard let ent = readdir(dir) else {
                if errno != 0 {
                    complete = false
                    unreadable.append(("", SyncFailure.current(side: side, "readdir \(path)")))
                }
                break
            }
            let nameLen = Int(ent.pointee.d_namlen)
            let name: String? = withUnsafeBytes(of: &ent.pointee.d_name) { raw in
                let bytes = raw.bindMemory(to: UInt8.self).prefix(nameLen)
                return String(bytes: bytes, encoding: .utf8)
            }
            guard let name else {
                // Not valid UTF-8: cannot be addressed safely. Never treat as absent.
                complete = false
                unreadable.append(("(nome ilegível)", SyncFailure(.incompatible, side: side, detail: "invalid UTF-8 name in \(path)",
                                                                  userMessage: "Um item tem um nome com codificação inválida e foi ignorado.")))
                continue
            }
            if name == "." || name == ".." { continue }

            var st = stat()
            if fstatat(dirfd(dir), name, &st, AT_SYMLINK_NOFOLLOW) != 0 {
                let code = errno
                if code == ENOENT { continue } // vanished between readdir and stat: genuinely gone
                complete = false
                unreadable.append((name, SyncFailure.from(errno: code, side: side, detail: "lstat \(path)/\(name)")))
                continue
            }
            let fmt = st.st_mode & S_IFMT
            let kind: EntryKind = fmt == S_IFREG ? .file : fmt == S_IFDIR ? .directory : fmt == S_IFLNK ? .symlink : .other
            var target: String?
            if kind == .symlink {
                var buf = [CChar](repeating: 0, count: Int(PATH_MAX) + 1)
                let n = readlinkat(dirfd(dir), name, &buf, Int(PATH_MAX))
                if n >= 0 {
                    target = String(decoding: buf[0..<n].map { UInt8(bitPattern: $0) }, as: UTF8.self)
                } else {
                    complete = false
                    unreadable.append((name, SyncFailure.current(side: side, "readlink \(path)/\(name)")))
                    continue
                }
            }
            entries.append(DirEntry(name: name, kind: kind, size: Int64(st.st_size), mtimeNs: timespecNs(st.st_mtimespec),
                                    mode: UInt16(st.st_mode & 0o7777), flags: st.st_flags, inode: UInt64(st.st_ino),
                                    linkTarget: target, device: Int32(st.st_dev), ctimeNs: timespecNs(st.st_ctimespec)))
        }
        return DirListing(entries: entries, complete: complete, unreadable: unreadable, device: dirDevice)
    }

    /// lstat wrapper.
    public static func lstatEntry(_ path: String) -> (stat?, Int32) {
        var st = stat()
        if lstat(path, &st) == 0 { return (st, 0) }
        return (nil, errno)
    }

    /// Counts regular files and links below a directory (for deletion impact). Directories not counted.
    public static func countFiles(_ path: String, bigFileThreshold: Int64, collectBig: (String, DirEntry) -> Void,
                                  relativeTo rel: String, cancel: CancellationToken? = nil, progress: JobProgress? = nil) -> Int {
        guard let listing = try? list(path, side: .destination) else { return 1 }
        progress?.tick()
        var count = 0
        for e in listing.entries {
            if cancel?.isCancelled == true { break }
            let childRel = RelPath.join(rel, e.name)
            if e.kind == .directory {
                count += countFiles(path + "/" + e.name, bigFileThreshold: bigFileThreshold, collectBig: collectBig,
                                    relativeTo: childRel, cancel: cancel, progress: progress)
            } else {
                count += 1
                if e.kind == .file, e.size >= bigFileThreshold { collectBig(childRel, e) }
            }
        }
        return count
    }
}
