import Foundation

/// The job owns one inventory of pending items. Unread subtrees survive reconciliation.
struct SyncIssueTracker {
    private let store: MirrorStore
    private let folderID: UUID
    private var known: [String: Issue]
    private var protected = Set<SyncScope>()
    private var reported = Set<String>()

    init(store: MirrorStore, folderID: UUID) {
        self.store = store
        self.folderID = folderID
        known = Dictionary(store.issues(folderID: folderID).map { ($0.relativePath, $0) }, uniquingKeysWith: { first, _ in first })
    }

    subscript(path: String) -> Issue? { known[path] }

    mutating func protect(_ path: String) {
        protected.insert(SyncScope(path: path, recursive: true))
    }

    mutating func keep(_ path: String) { reported.insert(path) }

    mutating func record(_ path: String, _ failure: SyncFailure) -> (MirrorStore.IssueChange, Issue) {
        keep(path)
        let result = store.upsertIssue(folderID: folderID, relativePath: path, failure: failure)
        known[path] = result.1
        return result
    }

    mutating func resolve(_ path: String) -> Issue? {
        guard known[path] != nil, !reported.contains(path) else { return nil }
        known[path] = nil
        return store.resolveIssue(folderID: folderID, relativePath: path)
    }

    func finish(scopes: [SyncScope]) -> [Issue] {
        guard !known.isEmpty else { return [] }
        let unread = ScopeIndex(protected)
        let eligible = known.values.filter { !unread.covers(issuePath: $0.relativePath) }
        return store.pruneKnown(eligible, folderID: folderID, scopes: scopes, keeping: reported)
    }
}
