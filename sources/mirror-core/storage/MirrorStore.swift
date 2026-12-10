import Foundation

/// Persistent local store: activity history, technical log, pending issues and per-folder stats.
/// All access is serialized on an internal queue; safe to call from any thread.
public final class MirrorStore: @unchecked Sendable {
    public struct FolderStats: Sendable, Hashable {
        public var lastSuccess: Date?
        public var fileCount: Int
        public var totalBytes: Int64
        public var initialDone: Bool
        public init(lastSuccess: Date? = nil, fileCount: Int = 0, totalBytes: Int64 = 0, initialDone: Bool = false) {
            self.lastSuccess = lastSuccess
            self.fileCount = fileCount
            self.totalBytes = totalBytes
            self.initialDone = initialDone
        }
    }

    /// Outcome of recording an issue, used to avoid repeating log lines and notifications.
    public enum IssueChange: Sendable { case new, changed, repeated }

    private let db: SQLiteDatabase
    private let queue = DispatchQueue(label: "mirror.store", qos: .utility)
    private var pendingActivity: [ActivityEntry] = []
    private var pendingTech: [(Date, TechLevel, String, String)] = []
    private var flushScheduled = false

    public static let activityHardCap = 500_000
    public static let techHardCap = 200_000

    public init(path: String) throws {
        db = try SQLiteDatabase(path: path)
        try migrate()
    }

    private func migrate() throws {
        try db.execute("""
        CREATE TABLE IF NOT EXISTS activity(
          id INTEGER PRIMARY KEY AUTOINCREMENT, ts REAL NOT NULL, kind TEXT NOT NULL, result TEXT NOT NULL,
          folder_id TEXT, folder_name TEXT, file_name TEXT, rel_path TEXT, src_path TEXT, dst_path TEXT,
          size INTEGER, message TEXT NOT NULL, attempts INTEGER, duration_ms INTEGER);
        CREATE INDEX IF NOT EXISTS activity_ts ON activity(ts);
        CREATE INDEX IF NOT EXISTS activity_folder ON activity(folder_id, ts);
        CREATE TABLE IF NOT EXISTS techlog(
          id INTEGER PRIMARY KEY AUTOINCREMENT, ts REAL NOT NULL, level TEXT NOT NULL, category TEXT NOT NULL, message TEXT NOT NULL);
        CREATE INDEX IF NOT EXISTS techlog_ts ON techlog(ts);
        CREATE TABLE IF NOT EXISTS issues(
          folder_id TEXT NOT NULL, rel_path TEXT NOT NULL, kind TEXT NOT NULL, message TEXT NOT NULL, errno INTEGER NOT NULL,
          attempts INTEGER NOT NULL, first_seen REAL NOT NULL, last_attempt REAL NOT NULL, next_retry REAL,
          PRIMARY KEY(folder_id, rel_path));
        CREATE INDEX IF NOT EXISTS issues_retry ON issues(next_retry);
        CREATE TABLE IF NOT EXISTS folder_stats(
          folder_id TEXT PRIMARY KEY, last_success REAL, file_count INTEGER NOT NULL, total_bytes INTEGER NOT NULL,
          initial_done INTEGER NOT NULL);
        CREATE TABLE IF NOT EXISTS meta(key TEXT PRIMARY KEY, value TEXT);
        """)
        try db.run("INSERT OR IGNORE INTO meta(key, value) VALUES('schema', '1')")
    }

    /// Quick structural check of the database file.
    public func isHealthy() -> Bool {
        queue.sync { ((try? db.query("PRAGMA quick_check") { $0.text(0) }) ?? []).first == "ok" }
    }

    // MARK: - Small persistent values

    public func meta(_ key: String) -> String? {
        queue.sync { ((try? db.query("SELECT value FROM meta WHERE key = ?", [.text(key)]) { $0.text(0) }) ?? []).first ?? nil }
    }

    /// Sets (or removes, with nil) a small persistent value.
    public func setMeta(_ key: String, _ value: String?) {
        queue.sync {
            if let value {
                _ = try? db.run("INSERT INTO meta(key, value) VALUES(?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value", [.text(key), .text(value)])
            } else {
                _ = try? db.run("DELETE FROM meta WHERE key = ?", [.text(key)])
            }
        }
    }

    // MARK: - Activity & technical log (batched)

    public func record(_ entry: ActivityEntry) {
        queue.async {
            self.pendingActivity.append(entry)
            self.scheduleFlush(immediate: self.pendingActivity.count >= 200)
        }
    }

    public func tech(_ level: TechLevel, _ category: String, _ message: String) {
        let now = Date()
        queue.async {
            self.pendingTech.append((now, level, category, message))
            self.scheduleFlush(immediate: self.pendingTech.count >= 200)
        }
        #if DEBUG
        if ProcessInfo.processInfo.environment["MIRROR_TRACE"] != nil {
            FileHandle.standardError.write("[\(level.rawValue)] \(category): \(message)\n".data(using: .utf8)!)
        }
        #endif
    }

    /// Writes buffered entries now. Blocks until done.
    public func flush() { queue.sync { flushLocked() } }

    private func scheduleFlush(immediate: Bool) {
        if immediate { flushLocked(); return }
        guard !flushScheduled else { return }
        flushScheduled = true
        queue.asyncAfter(deadline: .now() + 0.5) { self.flushLocked() }
    }

    private func flushLocked() {
        flushScheduled = false
        guard !pendingActivity.isEmpty || !pendingTech.isEmpty else { return }
        let acts = pendingActivity, techs = pendingTech
        pendingActivity.removeAll(keepingCapacity: true)
        pendingTech.removeAll(keepingCapacity: true)
        do {
            try db.transaction {
                for a in acts {
                    try db.run("""
                    INSERT INTO activity(ts, kind, result, folder_id, folder_name, file_name, rel_path, src_path, dst_path,
                                         size, message, attempts, duration_ms) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?)
                    """, [.date(a.timestamp), .text(a.kind.rawValue), .text(a.result.rawValue), .opt(a.folderID?.uuidString),
                          .opt(a.folderName), .opt(a.fileName), .opt(a.relativePath), .opt(a.sourcePath),
                          .opt(a.destinationPath), .opt(a.size), .text(a.message), .opt(a.attempts), .opt(a.durationMs)])
                }
                for t in techs {
                    try db.run("INSERT INTO techlog(ts, level, category, message) VALUES(?,?,?,?)",
                               [.date(t.0), .text(t.1.rawValue), .text(t.2), .text(t.3)])
                }
            }
        } catch {
            // The log must never take the app down. Report on stderr; entries are dropped.
            FileHandle.standardError.write("Mirror: failed to write log: \(error)\n".data(using: .utf8)!)
        }
    }

    public func activities(_ filter: ActivityFilter) -> [ActivityEntry] {
        queue.sync {
            flushLocked()
            var clauses: [String] = []
            var params: [SQLiteDatabase.Value] = []
            if let f = filter.from { clauses.append("ts >= ?"); params.append(.date(f)) }
            if let t = filter.to { clauses.append("ts < ?"); params.append(.date(t)) }
            if let id = filter.folderID { clauses.append("folder_id = ?"); params.append(.text(id.uuidString)) }
            if let q = filter.fileQuery?.trimmingCharacters(in: .whitespaces), !q.isEmpty {
                clauses.append("(file_name LIKE ? ESCAPE '\\' OR rel_path LIKE ? ESCAPE '\\')")
                let escaped = q.replacingOccurrences(of: "\\", with: "\\\\")
                    .replacingOccurrences(of: "%", with: "\\%").replacingOccurrences(of: "_", with: "\\_")
                params.append(.text("%\(escaped)%")); params.append(.text("%\(escaped)%"))
            }
            if let kinds = filter.kinds, !kinds.isEmpty {
                clauses.append("kind IN (\(kinds.map { _ in "?" }.joined(separator: ",")))")
                params += kinds.map { .text($0.rawValue) }
            }
            if let results = filter.results, !results.isEmpty {
                clauses.append("result IN (\(results.map { _ in "?" }.joined(separator: ",")))")
                params += results.map { .text($0.rawValue) }
            }
            let whereSQL = clauses.isEmpty ? "" : "WHERE " + clauses.joined(separator: " AND ")
            let sql = """
            SELECT id, ts, kind, result, folder_id, folder_name, file_name, rel_path, src_path, dst_path, size, message,
                   attempts, duration_ms FROM activity \(whereSQL) ORDER BY ts DESC, id DESC LIMIT \(max(1, filter.limit))
            """
            return (try? db.query(sql, params) { r in
                ActivityEntry(id: r.int(0), timestamp: Date(timeIntervalSince1970: r.double(1)),
                              kind: ActivityKind(rawValue: r.text(2) ?? "") ?? .info,
                              result: ActivityResult(rawValue: r.text(3) ?? "") ?? .info,
                              folderID: r.text(4).flatMap(UUID.init(uuidString:)), folderName: r.text(5),
                              fileName: r.text(6), relativePath: r.text(7), sourcePath: r.text(8),
                              destinationPath: r.text(9), size: r.optInt(10), message: r.text(11) ?? "",
                              attempts: r.optInt(12).map(Int.init), durationMs: r.optInt(13).map(Int.init))
            }) ?? []
        }
    }

    public func techEntries(limit: Int = 2000) -> [TechLogEntry] {
        queue.sync {
            flushLocked()
            return (try? db.query("SELECT id, ts, level, category, message FROM techlog ORDER BY id DESC LIMIT \(limit)") { r in
                TechLogEntry(id: r.int(0), timestamp: Date(timeIntervalSince1970: r.double(1)), level: r.text(2) ?? "",
                             category: r.text(3) ?? "", message: r.text(4) ?? "")
            }) ?? []
        }
    }

    /// Applies retention. Returns the number of rows removed.
    @discardableResult
    public func applyRetention(activityDays: Int, techDays: Int = 30, now: Date = Date()) -> Int {
        queue.sync {
            flushLocked()
            var removed = 0
            do {
                removed += try db.run("DELETE FROM activity WHERE ts < ?", [.date(now.addingTimeInterval(-Double(activityDays) * 86400))])
                removed += try db.run("DELETE FROM techlog WHERE ts < ?", [.date(now.addingTimeInterval(-Double(techDays) * 86400))])
                removed += try db.run("DELETE FROM activity WHERE id <= (SELECT id FROM activity ORDER BY id DESC LIMIT 1 OFFSET ?)",
                                      [.int(Int64(Self.activityHardCap))])
                removed += try db.run("DELETE FROM techlog WHERE id <= (SELECT id FROM techlog ORDER BY id DESC LIMIT 1 OFFSET ?)",
                                      [.int(Int64(Self.techHardCap))])
                if removed > 10_000 { try db.execute("PRAGMA wal_checkpoint(TRUNCATE)") }
            } catch {
                FileHandle.standardError.write("Mirror: retention failed: \(error)\n".data(using: .utf8)!)
            }
            return removed
        }
    }

    // MARK: - Issues

    /// Records a failure for an item. Returns whether it is new, changed class, or a repeat.
    @discardableResult
    public func upsertIssue(folderID: UUID, relativePath: String, failure: SyncFailure, now: Date = Date()) -> (IssueChange, Issue) {
        queue.sync {
            let existing = issueLocked(folderID: folderID, relativePath: relativePath)
            // A failure that knows when to try again ("saved less than 2 s ago") does not escalate the backoff of
            // its class: only real failed attempts (e.g. the file changed during the copy) do.
            let previous = existing?.kind == failure.kind ? existing!.attempts : 0
            let attempts = failure.retryAfter != nil ? max(previous, 1) : previous + 1
            let firstSeen = existing?.firstSeen ?? now
            let next = failure.retryAfter.map { now.addingTimeInterval(max(1, $0)) }
                ?? RetryPolicy.delay(for: failure.kind, attempts: attempts).map { now.addingTimeInterval($0) }
            let issue = Issue(folderID: folderID, relativePath: relativePath, kind: failure.kind, message: failure.message,
                              errno: failure.errno, attempts: attempts, firstSeen: firstSeen, lastAttempt: now, nextRetry: next)
            _ = try? db.run("""
            INSERT INTO issues(folder_id, rel_path, kind, message, errno, attempts, first_seen, last_attempt, next_retry)
            VALUES(?,?,?,?,?,?,?,?,?)
            ON CONFLICT(folder_id, rel_path) DO UPDATE SET kind=excluded.kind, message=excluded.message, errno=excluded.errno,
              attempts=excluded.attempts, last_attempt=excluded.last_attempt, next_retry=excluded.next_retry
            """, [.text(folderID.uuidString), .text(relativePath), .text(failure.kind.rawValue), .text(issue.message),
                  .int(Int64(failure.errno)), .int(Int64(attempts)), .date(firstSeen), .date(now), .opt(next)])
            let change: IssueChange = existing == nil ? .new : (existing!.kind != failure.kind ? .changed : .repeated)
            return (change, issue)
        }
    }

    /// Removes an issue. Returns the removed issue, if any.
    @discardableResult
    public func resolveIssue(folderID: UUID, relativePath: String) -> Issue? {
        queue.sync {
            guard let existing = issueLocked(folderID: folderID, relativePath: relativePath) else { return nil }
            _ = try? db.run("DELETE FROM issues WHERE folder_id = ? AND rel_path = ?", [.text(folderID.uuidString), .text(relativePath)])
            return existing
        }
    }

    /// After a scope was processed, removes issues inside it that were not reported again.
    /// `scopes` are (relative directory, recursive). Returns removed issues.
    public func pruneIssues(folderID: UUID, scopes: [SyncScope], keeping reported: Set<String>) -> [Issue] {
        queue.sync {
            let all = issuesLocked(folderID: folderID)
            var removed: [Issue] = []
            for issue in all where !reported.contains(issue.relativePath) {
                if scopes.contains(where: { $0.covers(issuePath: issue.relativePath) }) {
                    _ = try? db.run("DELETE FROM issues WHERE folder_id = ? AND rel_path = ?",
                                    [.text(folderID.uuidString), .text(issue.relativePath)])
                    removed.append(issue)
                }
            }
            return removed
        }
    }

    public func removeIssues(folderID: UUID) {
        queue.sync { _ = try? db.run("DELETE FROM issues WHERE folder_id = ?", [.text(folderID.uuidString)]) }
    }

    public func issues(folderID: UUID? = nil, limit: Int = .max) -> [Issue] {
        queue.sync { folderID.map { issuesLocked(folderID: $0) } ?? allIssuesLocked(limit: limit) }
    }

    /// Pushes an issue's next retry further (one more attempt counted). Used when a retry made no progress.
    public func postponeIssue(_ issue: Issue, now: Date = Date()) {
        queue.sync {
            let attempts = issue.attempts + 1
            let next = now.addingTimeInterval(RetryPolicy.delay(for: issue.kind, attempts: attempts) ?? 3600)
            _ = try? db.run("UPDATE issues SET attempts = ?, last_attempt = ?, next_retry = ? WHERE folder_id = ? AND rel_path = ?",
                            [.int(Int64(attempts)), .date(now), .date(next), .text(issue.folderID.uuidString), .text(issue.relativePath)])
        }
    }

    /// Number of issues per folder (whole table).
    public func issueCounts() -> [UUID: Int] {
        queue.sync {
            Dictionary(((try? db.query("SELECT folder_id, COUNT(*) FROM issues GROUP BY folder_id") { r in
                (r.text(0).flatMap(UUID.init(uuidString:)), Int(r.int(1)))
            }) ?? []).compactMap { $0.0 == nil ? nil : ($0.0!, $0.1) }, uniquingKeysWith: +)
        }
    }

    /// Issues whose retry time has come.
    public func dueIssues(now: Date = Date(), limit: Int) -> [Issue] {
        queue.sync {
            ((try? db.query("SELECT folder_id, rel_path, kind, message, errno, attempts, first_seen, last_attempt, next_retry FROM issues WHERE next_retry IS NOT NULL AND next_retry <= ? ORDER BY next_retry LIMIT \(limit)",
                            [.date(now)], row: Self.issueRow)) ?? []).compactMap { $0 }
        }
    }

    /// The earliest future retry among the given folders.
    public func nextRetry(after now: Date = Date(), folders: Set<UUID>) -> Date? {
        guard !folders.isEmpty else { return nil }
        return queue.sync {
            let ids = folders.map { "'\($0.uuidString)'" }.joined(separator: ",")
            return ((try? db.query("SELECT MIN(next_retry) FROM issues WHERE next_retry > ? AND folder_id IN (\(ids))", [.date(now)]) { r in
                r.optDouble(0).map { Date(timeIntervalSince1970: $0) }
            }) ?? []).first ?? nil
        }
    }

    private func issueLocked(folderID: UUID, relativePath: String) -> Issue? {
        (try? db.query("SELECT folder_id, rel_path, kind, message, errno, attempts, first_seen, last_attempt, next_retry FROM issues WHERE folder_id = ? AND rel_path = ?",
                       [.text(folderID.uuidString), .text(relativePath)], row: Self.issueRow))?.first ?? nil
    }

    private func issuesLocked(folderID: UUID) -> [Issue] {
        ((try? db.query("SELECT folder_id, rel_path, kind, message, errno, attempts, first_seen, last_attempt, next_retry FROM issues WHERE folder_id = ? ORDER BY first_seen",
                        [.text(folderID.uuidString)], row: Self.issueRow)) ?? []).compactMap { $0 }
    }

    private func allIssuesLocked(limit: Int = .max) -> [Issue] {
        let lim = limit == .max ? "" : " LIMIT \(limit)"
        return ((try? db.query("SELECT folder_id, rel_path, kind, message, errno, attempts, first_seen, last_attempt, next_retry FROM issues ORDER BY first_seen" + lim,
                               row: Self.issueRow)) ?? []).compactMap { $0 }
    }

    private static func issueRow(_ r: SQLiteDatabase.Row) -> Issue? {
        guard let fid = r.text(0).flatMap(UUID.init(uuidString:)), let kind = FailureClass(rawValue: r.text(2) ?? "") else { return nil }
        return Issue(folderID: fid, relativePath: r.text(1) ?? "", kind: kind, message: r.text(3) ?? "",
                     errno: Int32(r.int(4)), attempts: Int(r.int(5)), firstSeen: Date(timeIntervalSince1970: r.double(6)),
                     lastAttempt: Date(timeIntervalSince1970: r.double(7)),
                     nextRetry: r.optDouble(8).map { Date(timeIntervalSince1970: $0) })
    }

    // MARK: - Folder stats

    public func stats(folderID: UUID) -> FolderStats {
        queue.sync {
            ((try? db.query("SELECT last_success, file_count, total_bytes, initial_done FROM folder_stats WHERE folder_id = ?",
                            [.text(folderID.uuidString)]) { r in
                FolderStats(lastSuccess: r.optDouble(0).map { Date(timeIntervalSince1970: $0) }, fileCount: Int(r.int(1)),
                            totalBytes: r.int(2), initialDone: r.int(3) != 0)
            }) ?? []).first ?? FolderStats()
        }
    }

    public func saveStats(folderID: UUID, _ s: FolderStats) {
        queue.sync {
            _ = try? db.run("""
            INSERT INTO folder_stats(folder_id, last_success, file_count, total_bytes, initial_done) VALUES(?,?,?,?,?)
            ON CONFLICT(folder_id) DO UPDATE SET last_success=excluded.last_success, file_count=excluded.file_count,
              total_bytes=excluded.total_bytes, initial_done=excluded.initial_done
            """, [.text(folderID.uuidString), .opt(s.lastSuccess), .int(Int64(s.fileCount)), .int(s.totalBytes), .int(s.initialDone ? 1 : 0)])
        }
    }

    public func removeStats(folderID: UUID) {
        queue.sync { _ = try? db.run("DELETE FROM folder_stats WHERE folder_id = ?", [.text(folderID.uuidString)]) }
    }

    // MARK: - Export

    public enum ExportFormat: Sendable { case csv, text }

    public func export(_ filter: ActivityFilter, format: ExportFormat) -> String {
        let rows = activities(filter)
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        iso.timeZone = .current
        switch format {
        case .csv:
            func esc(_ s: String?) -> String {
                guard let s else { return "" }
                return "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\""
            }
            var out = "data_hora,operacao,resultado,pasta,arquivo,origem,destino,tamanho_bytes,mensagem,tentativas,duracao_ms\n"
            for r in rows.reversed() {
                out += [esc(iso.string(from: r.timestamp)), esc(r.kind.label), esc(r.result.label), esc(r.folderName),
                        esc(r.fileName), esc(r.sourcePath), esc(r.destinationPath), r.size.map(String.init) ?? "",
                        esc(r.message), r.attempts.map(String.init) ?? "", r.durationMs.map(String.init) ?? ""]
                    .joined(separator: ",") + "\n"
            }
            return out
        case .text:
            var out = ""
            for r in rows.reversed() {
                var line = "\(iso.string(from: r.timestamp))  [\(r.kind.label) · \(r.result.label)]  \(r.message)"
                if let s = r.sourcePath { line += "\n    origem: \(s)" }
                if let d = r.destinationPath { line += "\n    destino: \(d)" }
                out += line + "\n"
            }
            return out
        }
    }

    public func exportTechLog() -> String {
        let iso = ISO8601DateFormatter()
        return techEntries(limit: Self.techHardCap).reversed()
            .map { "\(iso.string(from: $0.timestamp)) [\($0.level)] \($0.category): \($0.message)" }
            .joined(separator: "\n") + "\n"
    }
}
