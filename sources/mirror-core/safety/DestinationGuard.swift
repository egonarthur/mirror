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

    public init(volumePath: String, rootPath: String, deviceID: Int32, caps: FileSystemCapabilities, markerToken: UUID? = nil) {
        self.volumePath = volumePath
        self.rootPath = rootPath
        self.deviceID = deviceID
        self.caps = caps
        self.markerToken = markerToken
    }

    public var internalDirectory: String { rootPath + "/" + DestinationGuard.internalDirName }
    public var temporaryDirectory: String { internalDirectory + "/tmp" }
    public func folderRoot(_ destinationName: String) -> String { rootPath + "/" + destinationName }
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
        guard real == ctx.rootPath || real.hasPrefix(ctx.rootPath + "/") else { throw guardFailure("\(path) resolves to \(real)") }
    }

    /// `path` itself (not followed) must be on the destination device and its parent inside the root.
    public static func verifyItem(_ path: String, _ ctx: DestinationContext) throws(SyncFailure) {
        try verifyDirectory((path as NSString).deletingLastPathComponent, ctx)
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
