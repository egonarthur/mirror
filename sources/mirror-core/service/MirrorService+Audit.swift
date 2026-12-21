import Foundation

extension MirrorService {
    static func auditKey(_ id: UUID) -> String { "audit.progress.\(id.uuidString)" }
    static func auditDoneKey(_ id: UUID) -> String { "audit.done.\(id.uuidString)" }

    /// Last completed audit of a folder (earlier versions kept a single date for all folders).
    private func lastAudit(of f: FolderMapping) -> Date? {
        store.meta(Self.auditDoneKey(f.id)).flatMap(Double.init).map { Date(timeIntervalSince1970: $0) } ?? preferences.lastAudit
    }

    func weeklyAuditDue(_ f: FolderMapping, now: Date) -> Bool {
        guard preferences.weeklyAudit else { return false }
        guard let last = lastAudit(of: f) else { return true }
        return now.timeIntervalSince(last) > 7 * 86400 || last > now.addingTimeInterval(86400) // clock moved back
    }

    // MARK: - Integrity audit

    /// Progress of a folder's audit round, persisted so that it survives restarts of the app and the Mac.
    struct AuditProgress: Codable, Sendable {
        var lastCompleted: String?
        var filesChecked = 0
        var bytesChecked: Int64 = 0
        var mismatches = 0
        var repaired = 0
        var notVerified = 0

        func adding(_ r: IntegrityAuditor.Result) -> AuditProgress {
            var p = self
            p.lastCompleted = r.lastCompleted ?? lastCompleted
            p.filesChecked += r.filesChecked
            p.bytesChecked += r.bytesChecked
            p.mismatches += r.mismatches.count
            p.repaired += r.repaired
            p.notVerified += r.notVerified
            return p
        }
    }

    private func loadAuditProgress(_ id: UUID) -> AuditProgress {
        guard let s = store.meta(Self.auditKey(id)), let p = try? JSONDecoder().decode(AuditProgress.self, from: Data(s.utf8)) else { return AuditProgress() }
        return p
    }

    private static func saveAuditProgress(_ p: AuditProgress, id: UUID, store: MirrorStore) {
        guard let data = try? JSONEncoder().encode(p) else { return }
        store.setMeta(auditKey(id), String(decoding: data, as: UTF8.self))
    }

    func startAudit(_ f: FolderMapping, ctx: DestinationContext) {
        generation += 1
        let gen = generation
        let token = CancellationToken(), yield = CancellationToken()
        job = RunningJob(folderID: f.id, kind: .audit, cancel: token, yield: yield, generation: gen, startedAt: Date())
        let base = loadAuditProgress(f.id)
        auditBase[gen] = base
        store.tech(.info, "integrity", "audit start #\(gen) \(f.displayName)\(base.lastCompleted.map { " resuming after \($0)" } ?? "")")
        let store = self.store, progress = self.progress
        worker.async { [weak self] in
            let auditor = IntegrityAuditor(folder: f, ctx: ctx, store: store, progress: progress, cancel: token, yield: yield,
                                           resumeAfter: base.lastCompleted) { partial in
                // Periodic checkpoint: a crash or forced quit loses at most the last few seconds of verification.
                Self.saveAuditProgress(base.adding(partial), id: f.id, store: store)
            }
            let result = auditor.run()
            guard let self else { return }
            self.control.async { self.finishAudit(gen, folder: f, result: result) }
        }
        publishSoon()
    }

    private func finishAudit(_ gen: Int, folder f: FolderMapping, result: IntegrityAuditor.Result) {
        let base = auditBase.removeValue(forKey: gen) ?? AuditProgress()
        guard job?.generation == gen else { returnedAbandoned(gen); return }
        job = nil
        afterJobReturned()
        let total = base.adding(result)
        if let failure = result.deviceFailure {
            // Never retried in a loop: the device is re-validated with backoff first.
            Self.saveAuditProgress(total, id: f.id, store: store)
            store.tech(.warning, "integrity", "audit \(f.displayName) stopped by device failure; will resume after \(total.lastCompleted ?? "-")")
            handleGlobalFailure(failure)
        } else if result.cancelled != nil {
            Self.saveAuditProgress(total, id: f.id, store: store)
        } else {
            store.setMeta(Self.auditKey(f.id), nil)
            let now = Date()
            store.setMeta(Self.auditDoneKey(f.id), String(now.timeIntervalSince1970))
            preferences.lastAudit = now
            runtime[f.id]?.auditRequested = false
            store.tech(.info, "integrity", "audit \(f.displayName): \(total.filesChecked) files, \(total.mismatches) mismatches, \(total.repaired) repaired, \(total.notVerified) not verified")
            store.record(ActivityEntry(kind: .integrity, result: total.mismatches > total.repaired || total.notVerified > 0 ? .info : .completed,
                                       folderID: f.id, folderName: f.displayName, size: total.bytesChecked,
                                       message: Self.auditMessage(total, folderName: f.displayName)))
        }
        publishSoon()
        kick()
    }

    static func auditMessage(_ t: AuditProgress, folderName: String) -> String {
        var parts = ["Verificação de integridade de \(folderName) concluída: \(t.filesChecked) arquivo\(t.filesChecked == 1 ? "" : "s") conferido\(t.filesChecked == 1 ? "" : "s")"]
        let pending = t.mismatches - t.repaired
        if t.mismatches == 0 { parts.append("nenhuma divergência") }
        if t.repaired > 0 { parts.append("\(t.repaired) cópia(s) divergente(s) substituída(s)") }
        if pending > 0 { parts.append("\(pending) divergência(s) ainda pendente(s), que serão copiadas novamente") }
        if t.notVerified > 0 { parts.append("\(t.notVerified) item(ns) não puderam ser verificados") }
        return parts.joined(separator: ", ") + "."
    }

    static func auditMessage(_ r: IntegrityAuditor.Result, folderName: String = "") -> String {
        let p = AuditProgress().adding(r)
        return auditMessage(p, folderName: folderName.isEmpty ? "todas as pastas" : folderName)
    }
}
