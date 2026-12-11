import Foundation
import CryptoKit

/// Job-confined ownership of top-level items in the optional flat-root mode.
/// Never treats the volume root as a managed directory. A persisted pending identity makes
/// installation recoverable across the rename/ledger boundary without adopting foreign items.
final class RootOwnership: @unchecked Sendable, Hashable {
    static func == (lhs: RootOwnership, rhs: RootOwnership) -> Bool { lhs === rhs }
    func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }

    struct Item: Codable { var name: String; var current: String?; var pending: String? }
    struct Record: Codable { var version = 1; var folderID: UUID; var token: UUID?; var sourcePath: String; var items: [String: Item] }
    let base: DestinationContext
    let volume: String
    private let path: String
    private var dirty = Set<String>()
    private var headerWritten = false
    private var record: Record
    private var sourceNames = Set<String>()
    private var sourceValidated = false

    init(_ ctx: DestinationContext, folder: FolderMapping) throws {
        base = ctx
        volume = ctx.volumeRealPath
        path = ctx.internalDirectory + "/root-\(folder.id.uuidString).json"
        record = Record(folderID: folder.id, token: ctx.markerToken, sourcePath: folder.sourcePath, items: [:])
        try DestinationGuard.verifyIdentity(ctx)
        try DestinationGuard.verifyDirectory(ctx.internalDirectory, ctx)
        let fd = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        if fd >= 0 {
            let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            var st = stat()
            guard fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG, st.st_dev == ctx.deviceID, st.st_size <= 131_072 else { throw blocked("registro de propriedade inválido") }
            let data = try handle.readToEnd() ?? Data()
            guard let stored = try? JSONDecoder().decode(Record.self, from: data), stored.version == 1,
                  stored.folderID == folder.id, stored.token == ctx.markerToken, stored.sourcePath == folder.sourcePath, stored.items.isEmpty,
                  stored.items.allSatisfy({ key, item in key == Self.key(item.name) && allowedName(item.name) }) else {
                throw blocked("registro de propriedade ilegível ou de outra associação")
            }
            record = stored
            headerWritten = true
            let directory = path + ".items"
            var directoryStat = stat()
            if lstat(directory, &directoryStat) == 0 {
                guard (directoryStat.st_mode & S_IFMT) == S_IFDIR, directoryStat.st_dev == base.deviceID,
                      DestinationGuard.realPath(directory) == directory else { throw blocked("diretório do registro inválido") }
                let listing = try TreeScanner.list(directory, side: .destination)
                guard listing.complete else { throw blocked("registro de propriedade incompleto") }
                for entry in listing.entries where entry.name != ".DS_Store" && !entry.name.hasPrefix("._") {
                    guard entry.kind == .file else { throw blocked("item inválido no registro") }
                    let itemFD = open(directory + "/" + entry.name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
                    guard itemFD >= 0 else { throw blocked("item do registro indisponível") }
                    let handle = FileHandle(fileDescriptor: itemFD, closeOnDealloc: true)
                    var itemStat = stat()
                    guard fstat(itemFD, &itemStat) == 0, (itemStat.st_mode & S_IFMT) == S_IFREG, itemStat.st_dev == base.deviceID, itemStat.st_size <= 16_384 else { throw blocked("item de propriedade inválido") }
                    let data = try handle.readToEnd() ?? Data()
                    guard let item = try? JSONDecoder().decode(Item.self, from: data), allowedName(item.name),
                          entry.name.lowercased() == Self.filename(Self.key(item.name)) else { throw blocked("item de propriedade inválido") }
                    record.items[Self.key(item.name)] = item
                }
            } else if errno != ENOENT { throw blocked("registro de propriedade indisponível") }
        } else if errno != ENOENT { throw blocked("não foi possível ler o registro de propriedade") }
        if !headerWritten, FileManager.default.fileExists(atPath: path + ".items") { throw blocked("cabeçalho do registro ausente") }
        // A pending inode installed before interruption is ours; a different inode is never adopted.
        var changed = false
        for (key, var item) in record.items {
            let actual = Self.stamp(volume + "/" + item.name)
            if let actual, pendingMatches(item, actual) { item.current = actual; item.pending = nil; record.items[key] = item; dirty.insert(key); changed = true }
            else if actual == nil { record.items[key] = nil; dirty.insert(key); changed = true }
        }
        if changed { try save() }
    }

    static func key(_ name: String) -> String { DestinationLayout.key(name) }
    static func stamp(_ path: String) -> String? {
        var st = stat()
        guard lstat(path, &st) == 0 else { return nil }
        return Self.identity(st)
    }

    private static func identity(_ st: stat) -> String {
        "\(st.st_ino):\(TreeScanner.timespecNs(st.st_birthtimespec)):\(st.st_mode & S_IFMT)"
    }

    private func pendingMatches(_ item: Item, _ actual: String) -> Bool {
        guard let pending = item.pending else { return false }
        if actual == pending { return true }
        // exFAT may keep the reserved directory-entry inode across rename while using the
        // temporary item's creation time. Both components were persisted before installation.
        guard let current = item.current else { return false }
        let p = pending.split(separator: ":"), c = current.split(separator: ":"), a = actual.split(separator: ":")
        guard p.count == 3, c.count == 3, a.count == 3 else { return false }
        return a[0] == c[0] && a[1] == p[1] && a[2] == p[2]
    }

    private func allowedName(_ name: String) -> Bool {
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), !name.contains("\0") else { return false }
        let rootName = (base.rootPath as NSString).lastPathComponent
        let reserved = [rootName, ".mirror", ".Spotlight-V100", ".fseventsd", ".Trashes", ".TemporaryItems", ".DocumentRevisions-V100", ".VolumeIcon.icns", ".DS_Store", "System Volume Information", "$RECYCLE.BIN", "lost+found"]
        return !reserved.contains { Self.key($0) == Self.key(name) }
    }

    func blocked(_ detail: String) -> SyncFailure {
        SyncFailure(.incompatible, side: .destination, detail: "root ownership: " + detail,
                    userMessage: "O item na raiz não foi criado pelo Mirror, foi substituído ou não pôde ser verificado. Ele foi preservado. Escolha uma pasta exclusiva ou resolva o conflito no dispositivo.")
    }

    private func component(_ target: String) -> String? {
        guard target.hasPrefix(volume + "/") else { return nil }
        let parts = target.dropFirst(volume.count + 1).split(separator: "/")
        guard !parts.contains(".."), !parts.contains(".") else { return nil }
        return parts.first.map(String.init)
    }

    func owns(_ name: String) -> Bool {
        var st = stat()
        guard lstat(volume + "/" + name, &st) == 0, st.st_dev == base.deviceID, allowedName(name), let entry = record.items[Self.key(name)],
              let actual = Self.stamp(volume + "/" + name) else { return false }
        return actual == entry.current || pendingMatches(entry, actual)
    }

    /// New names can only originate in a successfully listed source root; unknown destination names
    /// are omitted from deletion planning, while source collisions become ordinary per-item issues.
    func prepareSource(_ source: DirListing) {
        sourceValidated = true
        sourceNames = Set(source.entries.map { Self.key($0.name) })
    }

    func filter(_ source: inout DirListing, _ destination: inout DirListing) {
        sourceValidated = true
        sourceNames = Set(source.entries.map { Self.key($0.name) })
        var blockedNames = Set<String>()
        for entry in source.entries {
            let path = volume + "/" + entry.name
            var st = stat()
            if !allowedName(entry.name) || (lstat(path, &st) == 0 && !owns(entry.name)) {
                blockedNames.insert(Self.key(entry.name))
                source.unreadable.append((entry.name, blocked(entry.name)))
            }
        }
        // The protected name remains in `unreadable`, so the planner cannot derive a deletion.
        source.entries.removeAll { blockedNames.contains(Self.key($0.name)) }
        destination.entries.removeAll { !owns($0.name) || blockedNames.contains(Self.key($0.name)) }
    }

    func verifyPath(_ target: String, allowMissing: Bool = false) throws(SyncFailure) {
        if target == volume { return } // parent access only; verifyItem still refuses the root itself
        guard let name = component(target), allowedName(name) else { throw blocked(target) }
        var st = stat()
        let exists = lstat(volume + "/" + name, &st) == 0
        if exists { guard owns(name) else { throw blocked(name) } }
        else {
            guard allowMissing, sourceValidated, sourceNames.contains(Self.key(name)) else { throw blocked(name) }
        }
    }

    func isTopLevel(_ target: String) -> Bool { (target as NSString).deletingLastPathComponent == volume }

    func prepareInstall(_ temporary: String, to target: String) throws -> Bool {
        guard isTopLevel(target), let name = component(target), sourceValidated,
              sourceNames.contains(Self.key(name)), allowedName(name), let identity = Self.stamp(temporary) else { throw blocked(target) }
        try DestinationGuard.verifyIdentity(base)
        var st = stat()
        let exists = lstat(target, &st) == 0
        if exists { try verifyPath(target) }
        else if errno != ENOENT { throw SyncFailure.current(side: .destination, "root lstat \(target)") }
        var item = record.items[Self.key(name)] ?? Item(name: name)
        item.name = name; item.pending = identity
        record.items[Self.key(name)] = item
        dirty.insert(Self.key(name))
        try save()
        return exists
    }

    func installed(_ target: String, provingFD: Int32 = -1) throws {
        guard let name = component(target), var item = record.items[Self.key(name)], let actual = Self.stamp(target) else { throw blocked(target) }
        if provingFD >= 0 {
            var proof = stat()
            guard fstat(provingFD, &proof) == 0, proof.st_dev == base.deviceID, Self.identity(proof) == actual else { throw blocked("installed identity differs from the open temporary file") }
        } else if !pendingMatches(item, actual) { throw blocked("installed identity differs from the recorded pending item") }
        item.current = actual; item.pending = nil
        record.items[Self.key(name)] = item
        dirty.insert(Self.key(name))
        try save()
    }

    /// Native exclusive rename where supported. Otherwise reserve an exclusive empty target,
    /// record its identity, then atomically replace only that reservation. An interrupted new-file
    /// reservation remains owned and is recopied; no older complete copy is replaced by a partial.
    func install(_ temporary: String, to target: String) throws {
        let existed = try prepareInstall(temporary, to: target)
        var tempStat = stat()
        guard lstat(temporary, &tempStat) == 0 else { throw SyncFailure.current(side: .destination, "root temporary missing") }
        let isDirectory = (tempStat.st_mode & S_IFMT) == S_IFDIR
        let fd = open(temporary, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | (isDirectory ? O_DIRECTORY : 0))
        guard fd >= 0 || (tempStat.st_mode & S_IFMT) == S_IFLNK else { throw SyncFailure.current(side: .destination, "root temporary proof") }
        defer { if fd >= 0 { close(fd) } }
        try DestinationGuard.verifyIdentity(base)
        if !existed {
            if renameatx_np(AT_FDCWD, temporary, AT_FDCWD, target, UInt32(RENAME_EXCL)) == 0 {
                try installed(target, provingFD: fd); return
            }
            let code = errno
            guard code == ENOTSUP || code == EINVAL else { throw SyncFailure.from(errno: code, side: .destination, detail: "root exclusive install") }
            var reservedIdentity: String?
            if isDirectory {
                guard mkdir(target, 0o700) == 0 else { throw SyncFailure.current(side: .destination, "root exclusive directory reservation") }
                reservedIdentity = Self.stamp(target)
            } else {
                let reservation = open(target, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
                guard reservation >= 0 else { throw SyncFailure.current(side: .destination, "root exclusive file reservation") }
                var reservedStat = stat()
                if fstat(reservation, &reservedStat) == 0 { reservedIdentity = Self.identity(reservedStat) }
                close(reservation)
            }
            guard let reserved = reservedIdentity, Self.stamp(target) == reserved, let name = component(target), var item = record.items[Self.key(name)] else { throw blocked(target) }
            item.current = reserved; record.items[Self.key(name)] = item
            dirty.insert(Self.key(name))
            try save()
            try FaultInjection.check(base, .install, target)
        }
        try verifyPath(target)
        try DestinationGuard.verifyIdentity(base)
        if rename(temporary, target) != 0 {
            let code = errno
            if code == EPERM || code == EACCES {
                try verifyPath(target)
                _ = lchflags(target, 0)
                guard rename(temporary, target) == 0 else { throw SyncFailure.current(side: .destination, "root install after unlock") }
            } else { throw SyncFailure.from(errno: code, side: .destination, detail: "root install") }
        }
        try installed(target, provingFD: fd)
    }

    func removed(_ target: String) throws {
        guard isTopLevel(target), let name = component(target) else { return }
        record.items[Self.key(name)] = nil
        dirty.insert(Self.key(name))
        try save()
    }

    func createDirectory(_ target: String, mode: mode_t) throws {
        try DestinationGuard.verifyDirectory(base.temporaryDirectory, base)
        let tmp = base.temporaryDirectory + "/" + UUID().uuidString + ".clone"
        guard mkdir(tmp, mode) == 0 else { throw SyncFailure.current(side: .destination, "root mkdir temporary") }
        defer { _ = rmdir(tmp) }
        try install(tmp, to: target)
    }

    private static func filename(_ key: String) -> String {
        SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined() + ".json"
    }

    /// Each top-level item has its own small atomic record. Avoid rewriting a growing JSON index
    /// twice per file (quadratic I/O for sources with many top-level files).
    private func save() throws {
        try DestinationGuard.verifyIdentity(base)
        try DestinationGuard.verifyDirectory(base.internalDirectory, base)
        if !headerWritten {
            var header = record; header.items = [:]
            try writeRecord(try JSONEncoder().encode(header), to: path)
            headerWritten = true
        }
        let directory = path + ".items"
        if mkdir(directory, 0o700) != 0, errno != EEXIST { throw SyncFailure.current(side: .destination, "root ledger directory") }
        var st = stat()
        guard lstat(directory, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR, st.st_dev == base.deviceID,
              DestinationGuard.realPath(directory) == directory else { throw blocked("diretório do registro inválido") }
        for key in dirty {
            let itemPath = directory + "/" + Self.filename(key)
            if let item = record.items[key] { try writeRecord(try JSONEncoder().encode(item), to: itemPath) }
            else if unlink(itemPath) != 0, errno != ENOENT { throw SyncFailure.current(side: .destination, "root ledger remove") }
        }
        dirty.removeAll()
    }

    private func writeRecord(_ data: Data, to destination: String) throws {
        try DestinationGuard.verifyDirectory(base.temporaryDirectory, base)
        let tmp = base.temporaryDirectory + "/root-" + UUID().uuidString + ".partial"
        let fd = open(tmp, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw SyncFailure.current(side: .destination, "root ledger open") }
        defer { close(fd); _ = unlink(tmp) }
        try data.withUnsafeBytes { buffer in
            var offset = 0
            while offset < buffer.count {
                let count = write(fd, buffer.baseAddress!.advanced(by: offset), buffer.count - offset)
                if count < 0 { if errno == EINTR { continue }; throw SyncFailure.current(side: .destination, "root ledger write") }
                guard count > 0 else { throw blocked("gravação incompleta do registro") }
                offset += count
            }
        }
        guard DestinationOps.makeDurable(fd, caps: base.caps) else { throw SyncFailure.current(side: .destination, "root ledger durability") }
        try DestinationGuard.verifyIdentity(base)
        try DestinationGuard.verifyDirectory((destination as NSString).deletingLastPathComponent, base)
        guard rename(tmp, destination) == 0 else { throw SyncFailure.current(side: .destination, "root ledger rename") }
    }
}
