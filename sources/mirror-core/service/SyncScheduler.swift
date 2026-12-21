import Foundation

/// Select one job on the control queue. The service owns timers, I/O and job execution.
struct SyncScheduler {
    static let retryLimit = 500
    static let dirtyLimit = 5_000
    let now: Date
    let debounce: TimeInterval
    let maxDebounce: TimeInterval

    enum Decision {
        case full(FolderMapping)
        case events(FolderMapping, [SyncScope])
        case retry(FolderMapping, [Issue])
        case audit(FolderMapping)
        case idle(Date?)
    }

    func next(folders: [FolderMapping], runtime: [UUID: MirrorService.FolderRuntime],
              heldUntil: (FolderMapping) -> Date?, due: (Set<UUID>) -> [Issue],
              nextRetry: (Set<UUID>) -> Date?, audit: (FolderMapping) -> Bool) -> Decision {
        let active = folders.filter(\.isActive)
        var wake: Date?
        func consider(_ date: Date) { wake = min(wake ?? date, date) }
        var oldest: (folder: FolderMapping, since: Date)?
        var runnable = Set<UUID>()
        for folder in active {
            guard let state = runtime[folder.id] else { continue }
            if let until = heldUntil(folder) {
                consider(until)
                continue
            }
            if state.needsFull && state.held == nil {
                if let retry = state.sourceRetryAt, retry > now { consider(retry) }
                else { return .full(folder) }
            }
            guard state.sourceProblem == nil else { continue }
            runnable.insert(folder.id)
            guard !state.dirty.isEmpty else { continue }
            let since = state.firstDirtyAt ?? now
            let deadline = min((state.lastEventAt ?? now).addingTimeInterval(debounce),
                               since.addingTimeInterval(maxDebounce))
            if deadline > now { consider(deadline) }
            else if since < (oldest?.since ?? .distantFuture) { oldest = (folder, since) }
        }
        if let folder = oldest?.folder, let state = runtime[folder.id] {
            return .events(folder, Array(state.dirty))
        }
        let issues = due(runnable)
        if let first = issues.first, let folder = active.first(where: { $0.id == first.folderID }) {
            return .retry(folder, issues.filter { $0.folderID == folder.id })
        }
        if let folder = active.first(where: audit) { return .audit(folder) }
        if let retry = nextRetry(runnable) { consider(retry) }
        return .idle(wake)
    }
}

extension MirrorService.FolderRuntime {
    mutating func enqueue(_ scope: SyncScope, now: Date) {
        dirty.insert(scope)
        if dirty.count > SyncScheduler.dirtyLimit {
            dirty.removeAll()
            needsFull = true
        }
        firstDirtyAt = firstDirtyAt ?? now
        lastEventAt = now
        if sourceProblem != nil { sourceRetryAt = now }
    }
}
