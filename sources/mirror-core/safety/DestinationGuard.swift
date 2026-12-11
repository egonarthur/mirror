import Foundation

/// A validated destination. Created only by `DestinationValidator` after identity checks
/// (or directly by tests on temporary directories).
public struct DestinationContext: Sendable, Hashable {
    /// Mount point of the volume.
    public var volumePath: String
    /// Canonical path of the managed root (`<volume>/Mirror`). The only area the app writes to.
    public var rootPath: String
    /// `st_dev` of the volume, captured at validation.
    public var deviceID: Int32
    public var caps: FileSystemCapabilities
    /// Token of the marker found when the device was validated. When set, every job re-reads the
    /// marker before writing or deleting: `st_dev` and the mount path can be inherited by another device.
    public var markerToken: UUID?
    /// Canonical path of the one folder a job may change (1.0.5). Nil only for device-level contexts (marker,
    /// temporary files), whose area is the Mirror folder.
    public var managedPath: String?
    var rootOwnership: RootOwnership?

    public init(volumePath: String, rootPath: String, deviceID: Int32, caps: FileSystemCapabilities, markerToken: UUID? = nil) {
        self.volumePath = volumePath
        self.rootPath = rootPath
        self.deviceID = deviceID
        self.caps = caps
        self.markerToken = markerToken
    }

    public var internalDirectory: String { rootPath + "/" + DestinationGuard.internalDirName }
    public var temporaryDirectory: String { internalDirectory + "/tmp" }
    /// Where this context may create, update, move and delete.
    public var area: String { managedPath ?? rootPath }
    /// Canonical mount point.
    public var volumeRealPath: String { DestinationGuard.realPath(volumePath) ?? volumePath }
    /// Absolute (not yet resolved) path of a destination relative to the volume root.
    public func absolute(_ relative: String) -> String { volumeRealPath + "/" + relative }
    /// The same device, restricted to one managed folder.
    public func managing(_ path: String) -> DestinationContext { var c = self; c.managedPath = path; return c }
}

/// Last line of defence before any write or delete on the destination.
public enum DestinationGuard {
    public static let internalDirName = ".mirror"

    static func guardFailure(_ detail: String) -> SyncFailure {
        SyncFailure(.unknown, side: .destination, detail: "guard: " + detail,
                    userMessage: "Uma operação foi bloqueada porque o caminho no dispositivo apontava para fora da área do espelho.")
    }

    static func lost(_ detail: String) -> SyncFailure {
        SyncFailure(.destinationLost, side: .destination, errno: ENXIO, detail: detail)
    }

    /// The volume is still mounted at the same place and the managed root is on it.
    public static func verifyRootAlive(_ ctx: DestinationContext) throws(SyncFailure) {
        var vs = stat(), rs = stat(), sys = stat()
        guard lstat(ctx.volumePath, &vs) == 0, lstat(ctx.rootPath, &rs) == 0 else { throw lost("root missing: \(ctx.rootPath)") }
        guard vs.st_dev == ctx.deviceID, rs.st_dev == ctx.deviceID, (rs.st_mode & S_IFMT) == S_IFDIR else {
            throw lost("device changed under \(ctx.volumePath)")
        }
        // A real mount point is a different device than the directory that contains it
        // (unless tests run on a plain directory of the same device, which they declare by volumePath == rootPath's parent on "/").
        if lstat("/", &sys) == 0, sys.st_dev == ctx.deviceID, ctx.volumePath.hasPrefix("/Volumes/") {
            throw lost("\(ctx.volumePath) is no longer a mount point")
        }
    }

    /// The device still carries the marker it had when it was validated (same token).
    public static func verifyIdentity(_ ctx: DestinationContext) throws(SyncFailure) {
        try verifyRootAlive(ctx)
        guard let expected = ctx.markerToken else { return }
        let path = ctx.internalDirectory + "/volume.json"
        var st = stat()
        guard lstat(path, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG, st.st_dev == ctx.deviceID,
              let data = FileManager.default.contents(atPath: path) else {
            throw lost("identity: marker unreadable at \(path)")
        }
        struct TokenOnly: Decodable { var token: UUID }
        guard let marker = try? JSONDecoder().decode(TokenOnly.self, from: data), marker.token == expected else {
            throw lost("identity: marker token differs at \(path)")
        }
    }

    public static func isRootAlive(_ ctx: DestinationContext) -> Bool {
        do { try verifyRootAlive(ctx); return true } catch { return false }
    }

    /// `path` must be an existing directory on the destination device, inside the managed root
    /// after resolving every symbolic link.
    public static func verifyDirectory(_ path: String, _ ctx: DestinationContext) throws(SyncFailure) {
        var st = stat()
        guard lstat(path, &st) == 0 else {
            let code = errno
            if !isRootAlive(ctx) { throw lost("lstat \(path) failed and root is gone") }
            throw SyncFailure.from(errno: code, side: .destination, detail: "lstat dir \(path)")
        }
        guard (st.st_mode & S_IFMT) == S_IFDIR else { throw guardFailure("not a directory: \(path)") }
        guard st.st_dev == ctx.deviceID else {
            if !isRootAlive(ctx) { throw lost("device mismatch at \(path)") }
            throw guardFailure("other device at \(path)")
        }
        guard let real = realPath(path) else { throw SyncFailure.current(side: .destination, "realpath \(path)") }
        guard isAllowed(real, ctx) else { throw guardFailure("\(path) resolves to \(real), outside \(ctx.area)") }
    }

    /// Inside the context's area, or one of the device's internal directories (identity marker, temporary files).
    static func isAllowed(_ real: String, _ ctx: DestinationContext) -> Bool {
        if let ownership = ctx.rootOwnership {
            if real == ctx.internalDirectory || real == ctx.temporaryDirectory { return true }
            return (try? ownership.verifyPath(real)) != nil
        }
        let area = ctx.area
        if real == area || real.hasPrefix(area + "/") { return true }
        return real == ctx.internalDirectory || real == ctx.temporaryDirectory
    }

    /// A job's managed folder is on the volume, below its root, and is neither the Mirror folder (or one of
    /// its ancestors) nor inside the internal directory: a mirror pass there would delete the device's identity.
    public static func verifyManagedArea(_ ctx: DestinationContext) throws(SyncFailure) {
        guard let m = ctx.managedPath else { return }
        if let ownership = ctx.rootOwnership {
            guard m == ctx.volumeRealPath, ownership.volume == m else { throw guardFailure("invalid root ownership context") }
            return
        }
        let vol = ctx.volumeRealPath
        let k = { (p: String) in DestinationLayout.key(p) }
        guard k(m).hasPrefix(k(vol) + "/") else { throw guardFailure("managed folder not below the volume root: \(m)") }
        let root = k(ctx.rootPath), mk = k(m), internalK = k(ctx.internalDirectory)
        if mk == root || root.hasPrefix(mk + "/") || mk == internalK || mk.hasPrefix(internalK + "/") {
            throw guardFailure("managed folder overlaps the Mirror folder's internal area: \(m)")
        }
    }

    /// Identity of a directory on the device ("inode:birthtime-ns"): changes when it is deleted and recreated.
    public static func stamp(_ path: String) -> String? {
        var st = stat()
        guard lstat(path, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR else { return nil }
        let birth = Int64(st.st_birthtimespec.tv_sec) * 1_000_000_000 + Int64(st.st_birthtimespec.tv_nsec)
        return "\(st.st_ino):\(birth)"
    }

    /// `path` itself (not followed) must be on the destination device and its parent inside the root.
    public static func verifyItem(_ path: String, _ ctx: DestinationContext) throws(SyncFailure) {
        try verifyDirectory((path as NSString).deletingLastPathComponent, ctx)
        if let ownership = ctx.rootOwnership { try ownership.verifyPath(path) }
        // The managed folder itself is never an item to delete, move or change.
        if let real = realPath(path), real == ctx.area { throw guardFailure("the managed folder itself: \(path)") }
        var st = stat()
        guard lstat(path, &st) == 0 else { throw SyncFailure.current(side: .destination, "lstat item \(path)") }
        guard st.st_dev == ctx.deviceID else { throw guardFailure("item on other device: \(path)") }
        let name = (path as NSString).lastPathComponent
        guard name != "." && name != ".." && !name.isEmpty else { throw guardFailure("bad name \(path)") }
    }

    public static func realPath(_ path: String) -> String? {
        guard let p = realpath(path, nil) else { return nil }
        defer { free(p) }
        return String(cString: p)
    }
}

// MARK: - Managed folders (1.0.5)

extension DestinationContext {
    /// Where a folder's copy lives on this device (not yet resolved): legacy associations stay at
    /// `<Mirror>/<destinationName>`; associations with an explicit destination are relative to the volume root.
    public func destination(of folder: FolderMapping) -> String {
        if folder.mirrorsVolumeRoot == true { return volumeRealPath }
        if let rel = folder.destinationPath { return volumeRealPath + "/" + rel }
        return rootPath + "/" + folder.destinationName
    }
}

public enum ManagedFolder {
    /// Result of locating an association's folder on the device.
    public enum Location: Sendable, Equatable {
        /// Exists, is a real directory (not a link) whose parent chain has no links. Canonical path.
        case ready(String)
        /// Does not exist; its parent does (canonical path of the parent, name to create).
        case missing(parent: String, name: String)
        /// The parent folder chosen for the copy is gone (renamed or deleted on the device).
        case parentMissing(String)
        /// Something that is not a directory (file, link) occupies the name.
        case notDirectory(String)
    }

    /// Never follows links and never accepts a path that leaves the volume.
    public static func locate(_ ctx: DestinationContext, _ folder: FolderMapping) throws(SyncFailure) -> Location {
        try locate(ctx, path: ctx.destination(of: folder))
    }

    public static func locate(_ ctx: DestinationContext, path target: String) throws(SyncFailure) -> Location {
        let parent = (target as NSString).deletingLastPathComponent
        let name = (target as NSString).lastPathComponent
        var pst = stat()
        guard lstat(parent, &pst) == 0 else {
            let code = errno
            if !DestinationGuard.isRootAlive(ctx) { throw DestinationGuard.lost("parent of \(target): errno \(code)") }
            if code == ENOENT || code == ENOTDIR { return .parentMissing(parent) }
            throw SyncFailure.from(errno: code, side: .destination, detail: "lstat \(parent)")
        }
        guard (pst.st_mode & S_IFMT) == S_IFDIR else { return .parentMissing(parent) }
        guard pst.st_dev == ctx.deviceID else { throw DestinationGuard.lost("\(parent) is on another device") }
        guard let realParent = DestinationGuard.realPath(parent) else {
            throw SyncFailure.current(side: .destination, "realpath \(parent)")
        }
        let vol = ctx.volumeRealPath
        // A link anywhere in the chain changes the resolved parent: refused, never followed.
        guard realParent == vol || realParent.hasPrefix(vol + "/"),
              DestinationLayout.key(realParent) == DestinationLayout.key(parent) else {
            throw DestinationGuard.guardFailure("destination parent \(parent) resolves to \(realParent)")
        }
        var st = stat()
        let path = realParent + "/" + name
        guard lstat(path, &st) == 0 else {
            let code = errno
            if code == ENOENT { return .missing(parent: realParent, name: name) }
            throw SyncFailure.from(errno: code, side: .destination, detail: "lstat \(path)")
        }
        guard (st.st_mode & S_IFMT) == S_IFDIR else { return .notDirectory(path) }
        guard st.st_dev == ctx.deviceID else { throw DestinationGuard.lost("\(path) is on another device") }
        // Case-insensitive volumes: the folder's real name may differ in case from the stored one.
        guard let real = DestinationGuard.realPath(path), (real as NSString).deletingLastPathComponent == realParent else {
            throw DestinationGuard.guardFailure("destination \(path) does not resolve below \(realParent)")
        }
        return .ready(real)
    }

    /// Creates the folder inside an existing, verified parent. Intermediate folders are never created.
    public static func create(_ ctx: DestinationContext, parent: String, name: String) throws(SyncFailure) -> String {
        try DestinationGuard.verifyIdentity(ctx)
        let fd = open(parent, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard fd >= 0 else { throw SyncFailure.current(side: .destination, "open \(parent)") }
        defer { close(fd) }
        var st = stat()
        guard fstat(fd, &st) == 0, st.st_dev == ctx.deviceID else { throw DestinationGuard.lost("\(parent) is on another device") }
        if mkdirat(fd, name, 0o755) != 0, errno != EEXIST {
            throw SyncFailure.from(errno: errno, side: .destination, detail: "mkdir \(parent)/\(name)")
        }
        guard case .ready(let path) = try locate(ctx, path: parent + "/" + name) else {
            throw DestinationGuard.guardFailure("created folder not found: \(parent)/\(name)")
        }
        return path
    }

    /// No content other than Finder's metadata.
    public static func isEffectivelyEmpty(_ path: String) -> Bool? {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: path) else { return nil }
        return names.allSatisfy { $0 == ".DS_Store" }
    }
}
