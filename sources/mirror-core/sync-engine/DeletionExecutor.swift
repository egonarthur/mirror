import Foundation

/// Count before asking the policy. Every removal still goes through the guarded destination operations.
struct DeletionExecutor {
    let root: String
    let ops: DestinationOps

    struct Impact {
        var items: [(PendingItem, Int)] = []
        var total = 0
        var mirrorCount = 0
    }

    func measure(_ pending: [PendingItem], visibleFiles: Int, previousFiles: Int,
                 checkCancelled: () throws -> Void) throws -> Impact {
        var result = Impact()
        var visible = visibleFiles
        for item in pending {
            try checkCancelled()
            let count: Int
            if item.entry.kind == .directory {
                count = TreeScanner.countFiles(root + "/" + item.rel, bigFileThreshold: .max,
                                              collectBig: { _, _ in }, relativeTo: item.rel,
                                              cancel: ops.cancel, progress: ops.progress)
                visible += count
            } else {
                count = 1
            }
            result.items.append((item, count))
            result.total += count
        }
        try checkCancelled()
        result.mirrorCount = max(visible, previousFiles)
        return result
    }

    func execute(_ impact: Impact, perform: (String, () throws -> Void) throws -> Bool,
                 didRemove: (PendingItem, Int) -> Void) throws {
        for (item, count) in impact.items {
            if try perform(item.rel, { try ops.remove(root + "/" + item.rel) }) {
                didRemove(item, count)
            }
        }
    }
}
