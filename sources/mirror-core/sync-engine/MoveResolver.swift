import Foundation

typealias PendingItem = (rel: String, entry: DirEntry)

/// Only unambiguous candidates proceed to byte verification and a guarded move.
struct MoveResolver {
    private let caps: FileSystemCapabilities
    private var candidates: [Int64: [PendingItem]] = [:]
    private let bySize: [Int64: [PendingItem]]
    private(set) var consumed = Set<String>()

    init(deletions: [PendingItem], copies: [PendingItem], root: String, ops: DestinationOps, caps: FileSystemCapabilities) {
        // Candidates: big files that are about to be deleted somewhere in this folder's mirror.
        self.caps = caps
        bySize = Dictionary(grouping: copies, by: { $0.entry.size })
        for d in deletions {
            if d.entry.kind == .file, d.entry.size >= SyncRunner.bigFileThreshold {
                candidates[d.entry.size, default: []].append((d.rel, d.entry))
            } else if d.entry.kind == .directory {
                _ = TreeScanner.countFiles(root + "/" + d.rel, bigFileThreshold: SyncRunner.bigFileThreshold, collectBig: { rel, e in
                    candidates[e.size, default: []].append((rel, e))
                }, relativeTo: d.rel, cancel: ops.cancel, progress: ops.progress)
            }
        }
    }

    mutating func consume(_ path: String) { consumed.insert(path) }

    func uniqueMatch(for entry: DirEntry) -> String? {
        guard let bucket = candidates[entry.size] else { return nil }
        var match: String?
        for candidate in bucket where !consumed.contains(candidate.rel) {
            guard Planner.sameContent(entry, candidate.entry, caps: caps) else { continue }
            if match != nil { return nil }
            match = candidate.rel
        }
        guard let match, let sources = bySize[entry.size] else { return nil }
        var found = false
        for source in sources where Planner.sameContent(source.entry, entry, caps: caps) {
            if found { return nil }
            found = true
        }
        return match
    }
}
