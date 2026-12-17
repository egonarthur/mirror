import Foundation

/// Everything that must happen in one directory to make the destination equal to the source.
public struct DirPlan: Sendable {
    public struct Pair: Sendable, Hashable { public var src: DirEntry; public var dst: DirEntry }
    public struct Rename: Sendable, Hashable { public var from: String; public var to: String }

    /// Source directories missing at the destination: create, then reconcile their whole subtree.
    public var mkdirs: [DirEntry] = []
    /// Directories on both sides. Reconciled further only for recursive scopes.
    public var existingDirs: [Pair] = []
    /// Files/links missing at the destination.
    public var copies: [DirEntry] = []
    /// Files/links whose content differs.
    public var updates: [Pair] = []
    /// Same content, different permissions.
    public var modeFixes: [Pair] = []
    /// Regular files considered identical by size and date (candidates for the change-time check).
    public var unchangedFiles: [Pair] = []
    /// Destination name differs only in letter case (case-insensitive destination).
    public var caseRenames: [Rename] = []
    /// Destination item is a file/link/other of a different type: remove it, then create the source item.
    public var replaceNow: [Pair] = []
    /// Destination item is a directory but the source is not: delete (deferred, counted) then create.
    public var replaceAfterDeletion: [Pair] = []
    /// Destination directory renamed to match a renamed source directory with identical content.
    public var dirRenames: [Pair] = []
    /// Destination items with no source counterpart. Only filled when the source listing is complete.
    public var deletions: [DirEntry] = []
    /// Items that cannot be mirrored. Existing destination copies are preserved.
    public var issues: [(name: String, failure: SyncFailure)] = []
    /// Source entries that are not regular files, directories or links (sockets, FIFOs, devices).
    public var ignoredSpecial: [String] = []
    /// Number of regular files/links on each side (for statistics).
    public var sourceFileCount = 0
    public var sourceBytes: Int64 = 0
    public var destinationFileCount = 0

    public var isNoOp: Bool {
        mkdirs.isEmpty && copies.isEmpty && updates.isEmpty && modeFixes.isEmpty && caseRenames.isEmpty &&
            replaceNow.isEmpty && replaceAfterDeletion.isEmpty && dirRenames.isEmpty && deletions.isEmpty
    }
}

public struct PlanContext: Sendable {
    public var caps: FileSystemCapabilities
    public var exclusions: ExclusionMatcher
    /// Relative path of the directory being planned ("" = folder root).
    public var directory: String

    public init(caps: FileSystemCapabilities, exclusions: ExclusionMatcher, directory: String) {
        self.caps = caps
        self.exclusions = exclusions
        self.directory = directory
    }
}

/// Pure diff of one directory. No I/O except through the `childListing` closure (used only
/// to recognise renamed directories).
public enum Planner {
    public enum Side: Sendable { case source, destination }

    /// Desired permission bits on the destination: setuid/setgid dropped; directories always owner-rwx
    /// so the mirror stays manageable.
    public static func destinationMode(for src: DirEntry) -> UInt16 {
        let base = src.mode & 0o1777
        return src.kind == .directory ? base | 0o700 : base
    }

    public static func sameContent(_ src: DirEntry, _ dst: DirEntry, caps: FileSystemCapabilities) -> Bool {
        guard src.kind == dst.kind else { return false }
        switch src.kind {
        case .file:
            guard src.size == dst.size else { return false }
            let delta = abs(src.mtimeNs - dst.mtimeNs)
            if delta < caps.mtimeGranularityNs { return true }
            // FAT stores local time: after a daylight-saving change every date appears shifted by one hour.
            if caps.type == "msdos", abs(delta - 3_600_000_000_000) < caps.mtimeGranularityNs { return true }
            return false
        case .symlink:
            return src.linkTarget == dst.linkTarget
        case .directory, .other:
            return true
        }
    }

    public static func diff(source: DirListing, destination: DirListing, context ctx: PlanContext,
                            childListing: (Side, String) -> [DirEntry]? = { _, _ in nil }) -> DirPlan {
        var plan = DirPlan()
        let cs = ctx.caps.caseSensitive

        // 1. Filter both sides.
        var srcEntries: [DirEntry] = []
        var srcKeys = Set<String>()
        for e in source.entries {
            let rel = RelPath.join(ctx.directory, e.name)
            if ctx.exclusions.isExcluded(relativePath: rel, name: e.name, isDirectory: e.kind == .directory) { srcKeys.insert(NameFolding.key(e.name, caseSensitive: cs)); continue }
            if e.kind == .other { plan.ignoredSpecial.append(e.name); srcKeys.insert(NameFolding.key(e.name, caseSensitive: cs)); continue }
            // Another volume mounted inside the folder: never mirrored, and an existing copy is kept
            // (when it is unmounted the directory looks empty, which must not become deletions).
            if e.kind == .directory, source.device != 0, e.device != 0, e.device != source.device {
                plan.ignoredSpecial.append(e.name + " (outro volume)")
                srcKeys.insert(NameFolding.key(e.name, caseSensitive: cs))
                continue
            }
            srcEntries.append(e)
        }
        // Names that could not be read on the source protect their destination counterparts.
        for u in source.unreadable where !u.name.isEmpty { srcKeys.insert(NameFolding.key(u.name, caseSensitive: cs)) }
        srcEntries.sort { Array($0.name.utf8).lexicographicallyPrecedes(Array($1.name.utf8)) }

        let allSourceKeys = Set(source.entries.map { NameFolding.key($0.name, caseSensitive: cs) })
        var dstByKey: [String: DirEntry] = [:]
        var dstOrder: [String] = []
        for e in destination.entries {
            let rel = RelPath.join(ctx.directory, e.name)
            if ctx.exclusions.isExcluded(relativePath: rel, name: e.name, isDirectory: e.kind == .directory) { continue }
            let key = NameFolding.key(e.name, caseSensitive: cs)
            // AppleDouble companions written by macOS on formats without native xattrs.
            if !ctx.caps.nativeXattrs, e.name.hasPrefix("._"), !allSourceKeys.contains(key) { continue }
            if dstByKey[key] == nil { dstOrder.append(key) }
            dstByKey[key] = e
            if e.kind != .directory { plan.destinationFileCount += 1 }
        }

        // 2. Match source entries.
        var usedKeys = Set<String>()
        var matched = Set<String>()
        for src in srcEntries {
            let key = NameFolding.key(src.name, caseSensitive: cs)
            if src.kind != .directory { plan.sourceFileCount += 1; if src.kind == .file { plan.sourceBytes += src.size } }
            if usedKeys.contains(key) {
                plan.issues.append((src.name, SyncFailure(.incompatible, side: .destination, detail: "name collision on case-insensitive destination: \(src.name)",
                                                          userMessage: "Outro item com o mesmo nome (diferindo só em maiúsculas/minúsculas) já existe nesta pasta. O dispositivo não diferencia os dois.")))
                continue
            }
            usedKeys.insert(key)

            if src.kind == .file, let max = ctx.caps.maxFileSize, src.size > max {
                plan.issues.append((src.name, SyncFailure(.incompatible, side: .destination, errno: EFBIG, detail: "file exceeds format limit (\(src.size) > \(max))",
                                                          userMessage: "O arquivo é maior que 4 GB e o formato do dispositivo (FAT32) não aceita arquivos desse tamanho.")))
                if dstByKey[key] != nil { matched.insert(key) } // keep the old copy
                continue
            }

            guard let dst = dstByKey[key] else {
                if src.isDataless {
                    plan.issues.append((src.name, SyncFailure(.notMaterialized, side: .source, detail: "dataless item")))
                } else if src.kind == .directory {
                    plan.mkdirs.append(src)
                } else {
                    plan.copies.append(src)
                }
                continue
            }
            matched.insert(key)

            if src.isDataless {
                // Never download, never delete: the existing copy stays as is.
                plan.issues.append((src.name, SyncFailure(.notMaterialized, side: .source, detail: "dataless item")))
                continue
            }

            if src.kind != dst.kind {
                if dst.kind == .directory { plan.replaceAfterDeletion.append(.init(src: src, dst: dst)) }
                else { plan.replaceNow.append(.init(src: src, dst: dst)) }
                continue
            }

            if NameFolding.differsOnlyInCase(src.name, dst.name) {
                plan.caseRenames.append(.init(from: dst.name, to: src.name))
            }

            switch src.kind {
            case .directory:
                plan.existingDirs.append(.init(src: src, dst: dst))
                if ctx.caps.supportsPermissions, dst.mode != destinationMode(for: src) { plan.modeFixes.append(.init(src: src, dst: dst)) }
            case .file, .symlink:
                if !sameContent(src, dst, caps: ctx.caps) {
                    plan.updates.append(.init(src: src, dst: dst))
                } else {
                    if src.kind == .file { plan.unchangedFiles.append(.init(src: src, dst: dst)) }
                    if src.kind == .file, ctx.caps.supportsPermissions, dst.mode != destinationMode(for: src) {
                        plan.modeFixes.append(.init(src: src, dst: dst))
                    }
                }
            case .other:
                break
            }
        }

        // 3. Destination-only items. Never derived from an incomplete source listing.
        if source.complete {
            for key in dstOrder where !matched.contains(key) && !srcKeys.contains(key) {
                if let d = dstByKey[key] { plan.deletions.append(d) }
            }
        }

        // 4. Directory renames: a new source dir and a deleted destination dir with identical direct content.
        if !plan.mkdirs.isEmpty, plan.deletions.contains(where: { $0.kind == .directory }) {
            matchDirectoryRenames(&plan, ctx: ctx, childListing: childListing)
        }
        return plan
    }

    private static func matchDirectoryRenames(_ plan: inout DirPlan, ctx: PlanContext, childListing: (Side, String) -> [DirEntry]?) {
        let cs = ctx.caps.caseSensitive
        func signature(_ entries: [DirEntry]) -> [String: DirEntry] {
            Dictionary(entries.map { (NameFolding.key($0.name, caseSensitive: cs), $0) }, uniquingKeysWith: { a, _ in a })
        }
        func equivalent(_ s: [String: DirEntry], _ d: [String: DirEntry]) -> Bool {
            guard !s.isEmpty, s.count == d.count else { return false }
            // Subdirectories only compare by name: a signature made only of directories (or links) says
            // nothing about the content. At least one regular file must match by size and date.
            guard s.values.contains(where: { $0.kind == .file }) else { return false }
            for (k, se) in s {
                guard let de = d[k], se.kind == de.kind else { return false }
                if se.kind != .directory, !sameContent(se, de, caps: ctx.caps) { return false }
            }
            return true
        }
        let deletedDirs = plan.deletions.filter { $0.kind == .directory }
        guard deletedDirs.count <= 64, plan.mkdirs.count <= 64 else { return } // bound the cost
        let srcSigs = plan.mkdirs.map { (entry: $0, sig: childListing(.source, $0.name).map(signature)) }
        let dstSigs = deletedDirs.map { (entry: $0, sig: childListing(.destination, $0.name).map(signature)) }

        var pairs: [DirPlan.Pair] = []
        for s in srcSigs {
            guard let ss = s.sig else { continue }
            let candidates = dstSigs.filter { $0.sig.map { equivalent(ss, $0) } ?? false }
            guard candidates.count == 1 else { continue }
            let d = candidates[0]
            // Unique in the other direction too.
            let reverse = srcSigs.filter { $0.sig.map { equivalent($0, d.sig!) } ?? false }
            guard reverse.count == 1 else { continue }
            pairs.append(.init(src: s.entry, dst: d.entry))
        }
        guard !pairs.isEmpty else { return }
        let srcNames = Set(pairs.map(\.src.name)), dstNames = Set(pairs.map(\.dst.name))
        plan.mkdirs.removeAll { srcNames.contains($0.name) }
        plan.deletions.removeAll { $0.kind == .directory && dstNames.contains($0.name) }
        plan.dirRenames = pairs
    }
}
