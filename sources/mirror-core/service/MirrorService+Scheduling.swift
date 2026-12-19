import Foundation
import os

// File events, scheduling, running and finishing sync jobs, integrity audits.

extension MirrorService {
    // MARK: - File events

    func restartWatcher() {
        guard env.watchFiles else { return }
        let paths = config.folders.map(\.sourcePath)
        if watcher == nil {
            watcher = FSEventsWatcher(queue: control) { [weak self] events in self?.handle(events) }
        }
        if watcher?.paths == paths, watcher?.isRunning == true { return }
        if !(watcher?.start(paths: paths) ?? false) {
            store.tech(.error, "watcher", "FSEvents stream failed to start for \(paths.count) paths")
        }
    }

    func handle(_ events: [FSEventsWatcher.Event]) {
        let now = Date()
        var touched = false
        var counts: [UUID: Int] = [:]
        for e in events {
            if e.idsWrapped { continue }
            var path = e.path
            while path.count > 1 && path.hasSuffix("/") { path.removeLast() }
            for f in config.folders where path == f.sourcePath || path.hasPrefix(f.sourcePath + "/") || f.sourcePath.hasPrefix(path + "/") {
            guard var rt = runtime[f.id] else { continue }
            touched = true
            counts[f.id, default: 0] += 1
            if e.rootChanged || f.sourcePath.hasPrefix(path + "/") {
                rt.needsFull = true; rt.sourceRetryAt = nil
            } else if e.eventsWereDropped {
                rt.needsFull = true
            } else {
                let rel = path == f.sourcePath ? "" : String(path.dropFirst(f.sourcePath.count + 1))
                if Self.isInsideExcluded(rel, ExclusionMatcher(f.exclusions)) { runtime[f.id] = rt; continue }
                rt.dirty.insert(SyncScope(path: rel, recursive: e.mustRescanSubtree))
                if rt.dirty.count > 5000 { rt.dirty.removeAll(); rt.needsFull = true }
                rt.firstDirtyAt = rt.firstDirtyAt ?? now
                rt.lastEventAt = now
                if rt.sourceProblem != nil { rt.sourceRetryAt = now }
            }
            runtime[f.id] = rt
            }
        }
        guard touched else { return }
        for (id, count) in counts {
            var monitor = churn[id] ?? ChurnMonitor(limits: env.churnLimits)
            if monitor.record(count, at: now) == .started, let f = config.folders.first(where: { $0.id == id }) {
                store.tech(.info, "churn", "\(f.displayName): continuous changes; held, checked every \(Int(env.churnLimits.checkInterval))s, synced after \(Int(env.churnLimits.calm))s of quiet at a check")
                store.record(ActivityEntry(kind: .info, result: .info, folderID: f.id, folderName: f.displayName,
                                           message: "\(f.displayName) está sendo alterada continuamente e não será sincronizada enquanto isso. O Mirror confere a pasta a cada \(Self.minutes(env.churnLimits.checkInterval)) e a sincroniza quando as alterações pararem."))
            }
            churn[id] = monitor
        }
        updateActivityAssertion()
        // The audit gives way at the end of the file it is verifying (it resumes afterwards from there).
        if let j = job, j.isAudit { j.yield.cancel(.superseded) }
        publishSoon()
        kick()
    }

    /// Why folders changing continuously are not being synced, and when they will be (1.6.2).
    static func changingMessage(_ names: [String]) -> String {
        switch names.count {
        case 0, 1:
            let who = names.first.map { "A pasta \($0) está" } ?? "Uma pasta está"
            return "\(who) sendo alterada sem parar, por isso não está sendo sincronizada agora. Ela será sincronizada quando as alterações pararem."
        default:
            let list = names.dropLast().joined(separator: ", ") + " e " + names.last!
            return "As pastas \(list) estão sendo alteradas sem parar, por isso não estão sendo sincronizadas agora. Elas serão sincronizadas quando as alterações pararem."
        }
    }

    /// "30 minutos", "1 minuto", "45 segundos" (tests use short limits).
    static func minutes(_ interval: TimeInterval) -> String {
        let s = Int(interval.rounded())
        if s < 60 { return s == 1 ? "1 segundo" : "\(s) segundos" }
        let m = s / 60
        return m == 1 ? "1 minuto" : "\(m) minutos"
    }

    static func clock(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "pt_BR")
        f.dateFormat = "HH:mm"
        return f.string(from: date)
    }

    static func isInsideExcluded(_ rel: String, _ matcher: ExclusionMatcher) -> Bool { matcher.isInsideExcluded(rel) }

    // MARK: - Scheduling

    var canRun: Bool {
        guard !preferences.paused, !sleeping, !shuttingDown, spaceExhaustedAt == nil, case .ready = device else { return false }
        return true
    }

    func kick() {
        dispatchPrecondition(condition: .onQueue(control))
        guard job == nil, canRun, case .ready(let ctx) = device else { updateActivityAssertion(); publishSoon(); return }
        let now = Date()
        var nextWake: Date?
        func wake(_ d: Date) { nextWake = min(nextWake ?? d, d) }
        refreshChurn(now: now)

        // 1. Folders that need a full reconciliation (startup, reconnection, wake, settings, periodic).
        for f in config.folders where f.isActive {
            guard let rt = runtime[f.id], rt.needsFull, rt.held == nil else { continue }
            if let retry = rt.sourceRetryAt, retry > now { wake(retry); continue }
            if let until = heldBack(f, now: now) { wake(until); continue }
            startSync(f, scopes: [.full], full: true, ctx: ctx)
            return
        }
        // 2. Event-driven scopes, after the quiet period.
        // The folder that has waited longest goes first, so continuous churn in one folder never starves others.
        var dueFolder: (FolderMapping, Date)?
        for f in config.folders where f.isActive {
            guard let rt = runtime[f.id], !rt.dirty.isEmpty, rt.sourceProblem == nil else { continue }
            if let until = heldBack(f, now: now) { wake(until); continue }
            let due = min((rt.lastEventAt ?? now).addingTimeInterval(env.debounce), (rt.firstDirtyAt ?? now).addingTimeInterval(env.maxDebounce))
            if due <= now {
                let waiting = rt.firstDirtyAt ?? now
                if dueFolder == nil || waiting < dueFolder!.1 { dueFolder = (f, waiting) }
            } else {
                wake(due)
            }
        }
        if let (f, _) = dueFolder, let rt = runtime[f.id] {
            startSync(f, scopes: Array(rt.dirty), full: false, ctx: ctx)
            return
        }
        // 3. Retries of pending items (bounded query: only what is due, plus the next due date).
        let runnable = Set(config.folders.filter { $0.isActive && runtime[$0.id]?.sourceProblem == nil && heldBack($0, now: now) == nil }.map(\.id))
        var dueScopes: [UUID: Set<SyncScope>] = [:]
        for issue in store.dueIssues(now: now, limit: 500) where runnable.contains(issue.folderID) {
            guard let f = config.folders.first(where: { $0.id == issue.folderID }) else { continue }
            dueScopes[f.id, default: []].insert(retryScope(for: issue, folder: f))
        }
        if let next = store.nextRetry(after: now, folders: runnable) { wake(next) }
        if let (id, scopes) = dueScopes.first, let f = config.folders.first(where: { $0.id == id }) {
            retryingIssues = Set(store.dueIssues(now: now, limit: 500).filter { $0.folderID == id }.map(\.relativePath))
            startSync(f, scopes: Array(scopes), full: false, ctx: ctx)
            return
        }
        // 4. Integrity audit, per folder (weekly or on request), only when nothing else is pending. A folder
        // that cannot be verified now (source unavailable, deletions held, paused) never delays the others.
        for f in config.folders where auditEligible(f) && (runtime[f.id]?.auditRequested == true || weeklyAuditDue(f, now: now)) {
            startAudit(f, ctx: ctx)
            return
        }
        scheduleWake(nextWake)
        publishSoon()
    }

    private func retryScope(for issue: Issue, folder: FolderMapping) -> SyncScope {
        if issue.relativePath.isEmpty { return .full }
        var st = stat()
        if lstat(folder.sourcePath + "/" + issue.relativePath, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR {
            return SyncScope(path: issue.relativePath, recursive: true)
        }
        return SyncScope(path: RelPath.parent(issue.relativePath), recursive: false)
    }

    private func scheduleWake(_ date: Date?) {
        wakeTimer?.cancel()
        wakeTimer = nil
        wakeAt = date
        defer { updateActivityAssertion() }
        guard let date else { return }
        let t = DispatchSource.makeTimerSource(queue: control)
        t.schedule(deadline: .now() + max(0.05, date.timeIntervalSinceNow), leeway: .milliseconds(200))
        t.setEventHandler { [weak self] in self?.wakeTimer = nil; self?.kick() }
        t.resume()
        wakeTimer = t
    }

    private func auditEligible(_ f: FolderMapping) -> Bool {
        guard f.isActive, let rt = runtime[f.id] else { return false }
        return rt.verified && rt.held == nil && rt.sourceProblem == nil && churn[f.id]?.isChurning != true
    }

    /// Checks the folders changing continuously whose check is due: a quiet one leaves the state (its queued work
    /// then runs); one still changing waits for the next check, with nothing done.
    private func refreshChurn(now: Date) {
        for (id, var monitor) in churn {
            guard let f = config.folders.first(where: { $0.id == id }) else { churn[id] = nil; continue }
            switch monitor.refresh(now: now) {
            case .ended:
                store.tech(.info, "churn", "\(f.displayName): changes stopped")
                store.record(ActivityEntry(kind: .info, result: .info, folderID: f.id, folderName: f.displayName,
                                           message: "As alterações em \(f.displayName) pararam. A pasta será sincronizada agora."))
            case .postponed:
                store.tech(.info, "churn", "\(f.displayName): still changing at the check; next check at \(monitor.nextCheck.map(Self.clock) ?? "?")")
            case .started, nil:
                break
            }
            churn[id] = monitor
        }
    }

    /// When a folder changing continuously may be synced again; nil when it is not held back. A folder still
    /// making its first copy, or one the user asked to sync now, is never held back.
    func heldBack(_ f: FolderMapping, now: Date) -> Date? {
        guard let until = churn[f.id]?.heldUntil(now: now), !manualSync.contains(f.id) else { return nil }
        return store.stats(folderID: f.id).initialDone ? until : nil
    }

    static func auditKey(_ id: UUID) -> String { "audit.progress.\(id.uuidString)" }
    static func auditDoneKey(_ id: UUID) -> String { "audit.done.\(id.uuidString)" }

    /// Last completed audit of a folder (earlier versions kept a single date for all folders).
    private func lastAudit(of f: FolderMapping) -> Date? {
        store.meta(Self.auditDoneKey(f.id)).flatMap(Double.init).map { Date(timeIntervalSince1970: $0) } ?? preferences.lastAudit
    }

    private func weeklyAuditDue(_ f: FolderMapping, now: Date) -> Bool {
        guard preferences.weeklyAudit else { return false }
        guard let last = lastAudit(of: f) else { return true }
        return now.timeIntervalSince(last) > 7 * 86400 || last > now.addingTimeInterval(86400) // clock moved back
    }

    private func startSync(_ f: FolderMapping, scopes: [SyncScope], full: Bool, ctx: DestinationContext) {
        generation += 1
        let gen = generation
        let token = CancellationToken()
        var rt = runtime[f.id] ?? FolderRuntime()
        manualSync.remove(f.id)
        // Only what this job covers leaves the queue. A retry job must not swallow changes that are still in
        // their quiet period elsewhere in the folder (they were lost until the next event or hourly pass).
        rt.dirty = full ? [] : Self.remainingDirty(rt.dirty, after: scopes)
        if rt.dirty.isEmpty { rt.firstDirtyAt = nil }
        if full { rt.needsFull = false }
        let approved = rt.approvedDeletions
        let cloneFrom = full ? rt.cloneFrom : nil
        if full { rt.cloneFrom = nil }
        runtime[f.id] = rt
        job = RunningJob(folderID: f.id, kind: .sync(scopes: scopes, full: full), cancel: token, yield: CancellationToken(), generation: gen, startedAt: Date())
        let stats = store.stats(folderID: f.id)
        if full && !stats.initialDone {
            store.record(ActivityEntry(kind: .syncStarted, result: .started, folderID: f.id, folderName: f.displayName,
                                       sourcePath: f.sourcePath, destinationPath: ctx.destination(of: f),
                                       message: "Primeira cópia de \(f.displayName) iniciada."))
        }
        store.tech(.info, "job", "start #\(gen) \(f.displayName) scopes=\(scopes.map(\.description).prefix(10)) full=\(full)")
        // A folder under review (configuration restored from the backup) holds every deletion.
        let underReview = config.foldersUnderReview?.contains(f.id) == true
        let policy = underReview ? MassDeletionPolicy(enabled: true, maxFiles: 0) : config.massDeletion
        let store = self.store, progress = self.progress
        worker.async { [weak self] in
            var jobFolder = f
            var cloned: String?
            if let old = cloneFrom, token.reason == nil {
                cloned = DestinationOps.clonePreviousCopy(ctx, from: old, to: f)
                if let stamp = cloned {
                    jobFolder.destinationStamp = stamp
                    store.tech(.info, "destination", "reused previous copy of \(f.displayName) (clone of \(old))")
                } else {
                    store.tech(.info, "destination", "previous copy of \(f.displayName) not reusable here; copying from the Mac")
                }
            }
            let runner = SyncRunner(folder: jobFolder, ctx: ctx, store: store, progress: progress, cancel: token, policy: policy, approvedDeletions: approved)
            var outcome = runner.run(scopes: scopes)
            if outcome.destinationStamp == nil { outcome.destinationStamp = cloned }
            let result = outcome
            guard let self else { return }
            self.control.async { self.finishSync(gen, folder: f, scopes: scopes, full: full, outcome: result, firstCopy: full && !stats.initialDone) }
        }
        publishSoon()
    }

    /// Pending scopes not covered by the scopes a job is about to process.
    static func remainingDirty(_ dirty: Set<SyncScope>, after scopes: [SyncScope]) -> Set<SyncScope> {
        dirty.filter { d in
            !scopes.contains { s in
                s == d || (s.recursive && (s.path.isEmpty || d.path == s.path || d.path.hasPrefix(s.path + "/")))
            }
        }
    }

    private func finishSync(_ gen: Int, folder f: FolderMapping, scopes: [SyncScope], full: Bool, outcome: JobOutcome, firstCopy: Bool) {
        guard job?.generation == gen else {
            returnedAbandoned(gen)
            return
        }
        job = nil
        afterJobReturned()
        store.tech(.info, "job", "end #\(gen) \(f.displayName): \(outcome.end) changes=\(outcome.changes) failures=\(outcome.failures) \(outcome.durationMs)ms")
        guard var rt = runtime[f.id] else { kick(); return }
        recordDestinationState(f, outcome: outcome, rt: &rt)
        if outcome.bytes > 0, store.meta(Self.allocatedKey(f.id)) == nil {
            let copied = (store.meta(Self.copiedKey(f.id)).flatMap(Int64.init) ?? 0) + outcome.bytes
            store.setMeta(Self.copiedKey(f.id), String(copied))
        }

        func requeue() {
            if full { rt.needsFull = true } else { rt.dirty.formUnion(scopes); rt.firstDirtyAt = rt.firstDirtyAt ?? Date() }
        }

        switch outcome.end {
        case .completed:
            lostBackoff = 0
            if rt.sourceProblem != nil {
                store.record(ActivityEntry(kind: .info, result: .info, folderID: f.id, folderName: f.displayName,
                                           message: "A pasta de origem \(f.displayName) está acessível novamente."))
            }
            rt.sourceProblem = nil
            rt.sourceRetryAt = nil
            var stats = store.stats(folderID: f.id)
            if let held = outcome.heldDeletion {
                rt.held = held
                notify(id: "held-\(f.id)", title: "Confirme as exclusões",
                       body: "\(held.count) itens deixariam de existir no espelho de \(f.displayName). Abra o Mirror para confirmar.", force: true)
            } else {
                rt.approvedDeletions = 0
            }
            if full, outcome.heldDeletion == nil, outcome.deleted == 0, config.foldersUnderReview?.contains(f.id) == true {
                // A complete pass found nothing to delete: the restored configuration matches this mirror.
                config.foldersUnderReview?.removeAll { $0 == f.id }
                try? saveConfig()
                store.tech(.info, "safety", "deletion review of \(f.displayName) ended: full pass needed no deletion")
            }
            if full {
                if outcome.heldDeletion == nil && !outcome.destinationReplaced { rt.verified = true }
                if let scan = outcome.fullScan { stats.fileCount = scan.files; stats.totalBytes = scan.bytes }
                if let allocated = outcome.fullScanAllocated {
                    store.setMeta(Self.allocatedKey(f.id), String(allocated))
                    store.setMeta(Self.copiedKey(f.id), nil)
                }
                if firstCopy, store.meta(Self.auditDoneKey(f.id)) == nil {
                    // Just written: the first content check is due a week from now, like the others.
                    store.setMeta(Self.auditDoneKey(f.id), String(Date().timeIntervalSince1970))
                }
                if firstCopy && outcome.failures == 0 && outcome.heldDeletion == nil {
                    stats.initialDone = true
                    store.record(ActivityEntry(kind: .syncCompleted, result: .completed, folderID: f.id, folderName: f.displayName,
                                               message: "Primeira cópia de \(f.displayName) concluída: \(stats.fileCount) arquivos."))
                } else if firstCopy {
                    stats.initialDone = true
                    store.record(ActivityEntry(kind: .syncCompleted, result: .completed, folderID: f.id, folderName: f.displayName,
                                               message: "Primeira cópia de \(f.displayName) concluída. Alguns itens estão pendentes."))
                }
            }
            stats.lastSuccess = Date()
            store.saveStats(folderID: f.id, stats)
            if outcome.changes > 0 && !firstCopy {
                let n = outcome.changes
                store.record(ActivityEntry(kind: .syncCompleted, result: .completed, folderID: f.id, folderName: f.displayName,
                                           size: outcome.bytes, message: "\(n) \(n == 1 ? "item sincronizado" : "itens sincronizados") em \(f.displayName).",
                                           durationMs: outcome.durationMs))
            }
        case .cancelled(let reason):
            requeue()
            store.tech(.info, "job", "cancelled: \(reason.rawValue)")
        case .aborted(let failure):
            requeue()
            handleGlobalFailure(failure)
        case .sourceUnavailable(let failure):
            if rt.sourceProblem?.detail != failure.detail {
                store.record(ActivityEntry(kind: .failed, result: .failed, folderID: f.id, folderName: f.displayName, sourcePath: f.sourcePath,
                                           message: "\(f.displayName): \(failure.message)"))
                notify(id: "source-\(f.id)", title: "Pasta de origem indisponível", body: "\(f.displayName): \(failure.message) Nenhuma cópia foi apagada.")
            }
            rt.sourceProblem = failure
            rt.sourceRetryAt = Date().addingTimeInterval(300)
            rt.needsFull = true
        }
        runtime[f.id] = rt
        // Progress guarantee: an issue retried by this job that is still due (neither re-reported nor
        // resolved) is pushed back, so a retry can never spin in a tight loop.
        if !retryingIssues.isEmpty {
            let stillDue = store.dueIssues(now: Date(), limit: 500).filter { $0.folderID == f.id && retryingIssues.contains($0.relativePath) }
            for issue in stillDue { store.postponeIssue(issue) }
            if !stillDue.isEmpty { store.tech(.warning, "schedule", "postponed \(stillDue.count) issue(s) not settled by their retry job") }
            retryingIssues.removeAll()
        }
        notifyAttentionIfNeeded()
        publishSoon()
        kick()
    }

    private func handleGlobalFailure(_ failure: SyncFailure) {
        store.tech(.error, "job", "global failure: \(failure)")
        switch failure.kind {
        case .destinationFull:
            spaceExhaustedAt = Date()
            spaceAtExhaustion = refreshLiveVolume()?.availableCapacity ?? liveVolume?.availableCapacity ?? 0
            store.record(ActivityEntry(kind: .failed, result: .failed, message: failure.message))
            notify(id: "full", title: "Dispositivo sem espaço", body: "O dispositivo está sem espaço disponível. A sincronização continuará quando houver espaço.")
        case .destinationReadOnly:
            device = .problem(.readOnly)
        default:
            // Released for an eject a moment ago: an operation that hit the unmounting volume is expected.
            if case .disconnected = device, ejected { store.tech(.info, "job", "stopped by the eject"); return }
            // Lost (or unexplained failure on the destination): re-check the device, with backoff if it is still mounted.
            device = .disconnected
            lostBackoff = min(max(lostBackoff * 3, 10), 600)
            deviceRetryAt = Date().addingTimeInterval(lostBackoff)
            let delay = lostBackoff
            control.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, case .disconnected = self.device else { return }
                self.deviceRetryAt = nil
                self.validateDevice(reason: "after failure")
            }
            // Only to tell "unplugged" from "still mounted" in the history; the re-validation itself waits.
            guard let dest = config.destination else { return }
            let listVolumes = env.volumes
            guard let probe = gate.run({ () -> (volumes: [VolumeInfo], gone: Bool) in
                let v = listVolumes()
                if case .notConnected = DestinationValidator.validate(dest, among: v) { return (v, true) }
                return (v, false)
            }) else { deviceNotResponding("after failure"); return }
            volumes = probe.volumes
            if probe.gone {
                store.record(ActivityEntry(kind: .deviceDisconnected, result: .info, message: "\(dest.volumeName) desconectado."))
                currentVolume = nil
                liveVolume = nil
            }
        }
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

    private func startAudit(_ f: FolderMapping, ctx: DestinationContext) {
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

    /// The current job returned. If it had been stuck (another abandoned job blocking a new abandonment),
    /// the device is checked again now that the worker is free.
    private func afterJobReturned() {
        refreshLiveVolumeIfReady()
        guard waitingForStuckWorker else { return }
        waitingForStuckWorker = false
        if case .problem(.notResponding) = device, !gate.isStuck { validateDevice(reason: "job returned") }
    }

    /// Free space shown in the interface is refreshed after each job (cheap; through the gate).
    private func refreshLiveVolumeIfReady() {
        if case .ready = device { refreshLiveVolume() }
    }

    /// A job given up by the health monitor finally returned: its result is ignored (its folder was already
    /// requeued) and the worker it occupied is free again.
    private func returnedAbandoned(_ gen: Int) {
        store.tech(.warning, "job", "ignored result of abandoned job #\(gen)")
        if abandonedJobs.remove(gen) != nil, waitingForStuckWorker, abandonedJobs.isEmpty {
            waitingForStuckWorker = false
            store.tech(.info, "health", "abandoned worker returned")
            // If the current job is still stuck, the health monitor can now give it up (one abandoned at a time).
            if job == nil, case .problem(.notResponding) = device { validateDevice(reason: "worker returned") }
        }
    }
}
