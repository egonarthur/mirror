import Foundation
import os

// File events and sync job lifecycle.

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
        var counts: [UUID: Int] = [:]
        var matchers: [UUID: ExclusionMatcher] = [:]
        for event in events where !event.idsWrapped {
            var path = event.path
            while path.count > 1 && path.hasSuffix("/") { path.removeLast() }
            for f in config.folders where path == f.sourcePath || path.hasPrefix(f.sourcePath + "/") || f.sourcePath.hasPrefix(path + "/") {
                guard runtime[f.id] != nil else { continue }
                counts[f.id, default: 0] += 1
                if event.rootChanged || f.sourcePath.hasPrefix(path + "/") {
                    runtime[f.id]?.needsFull = true
                    runtime[f.id]?.sourceRetryAt = nil
                } else if event.eventsWereDropped {
                    runtime[f.id]?.needsFull = true
                } else {
                    let rel = path == f.sourcePath ? "" : String(path.dropFirst(f.sourcePath.count + 1))
                    if matchers[f.id] == nil { matchers[f.id] = ExclusionMatcher(f.exclusions) }
                    guard matchers[f.id]?.isInsideExcluded(rel) != true else { continue }
                    runtime[f.id]?.enqueue(SyncScope(path: rel, recursive: event.mustRescanSubtree), now: now)
                }
            }
        }
        guard !counts.isEmpty else { return }
        for (id, count) in counts {
            var monitor = churn[id] ?? ChurnMonitor(limits: env.churnLimits)
            if monitor.record(count, at: now) == .started, let f = config.folders.first(where: { $0.id == id }) {
                store.tech(.info, "churn", "\(f.displayName): continuous changes; held, checked every \(Int(env.churnLimits.checkInterval))s, synced after \(Int(env.churnLimits.calm))s of quiet at a check")
                store.record(ActivityEntry(kind: .info, result: .info, folderID: f.id, folderName: f.displayName,
                                           message: "\(f.displayName) está sendo alterada continuamente e não será sincronizada enquanto isso. O Mirror confere a pasta a cada \(Self.duration(env.churnLimits.checkInterval)) e a sincroniza quando as alterações pararem."))
            }
            churn[id] = monitor
        }
        updateActivityAssertion()
        // The audit gives way at the end of the file it is verifying (it resumes afterwards from there).
        if let j = job, j.isAudit { j.yield.cancel(.superseded) }
        publishSoon()
        kick()
    }

    /// Why folders changing continuously are not being synced, and when they will be.
    static func changingMessage(_ names: [String]) -> String {
        guard names.count > 1, let last = names.last else {
            let who = names.first.map { "A pasta \($0) está" } ?? "Uma pasta está"
            return "\(who) sendo alterada sem parar, por isso não está sendo sincronizada agora. Ela será sincronizada quando as alterações pararem."
        }
        let list = names.dropLast().joined(separator: ", ") + " e " + last
        return "As pastas \(list) estão sendo alteradas sem parar, por isso não estão sendo sincronizadas agora. Elas serão sincronizadas quando as alterações pararem."
    }

    /// "30 minutos", "1 minuto"; seconds below a minute (tests use short limits).
    static func duration(_ interval: TimeInterval) -> String {
        let s = Int(interval.rounded())
        if s < 60 { return s == 1 ? "1 segundo" : "\(s) segundos" }
        return s / 60 == 1 ? "1 minuto" : "\(s / 60) minutos"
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
        refreshChurn(now: now)
        let scheduler = SyncScheduler(now: now, debounce: env.debounce, maxDebounce: env.maxDebounce)
        let next = scheduler.next(folders: config.folders, runtime: runtime,
                                  heldUntil: { heldBack($0, now: now) },
                                  due: { store.dueIssues(now: now, limit: SyncScheduler.retryLimit, folders: $0) },
                                  nextRetry: { store.nextRetry(after: now, folders: $0) },
                                  audit: { auditEligible($0) && (runtime[$0.id]?.auditRequested == true || weeklyAuditDue($0, now: now)) })
        switch next {
        case .full(let folder):
            startSync(folder, scopes: [.full], full: true, ctx: ctx)
        case .events(let folder, let scopes):
            startSync(folder, scopes: scopes, full: false, ctx: ctx)
        case .retry(let folder, let issues):
            retryingIssues = Set(issues.map(\.relativePath))
            let scopes = Set(issues.map { retryScope(for: $0, folder: folder) })
            startSync(folder, scopes: Array(scopes), full: false, ctx: ctx)
        case .audit(let folder):
            startAudit(folder, ctx: ctx)
        case .idle(let date):
            scheduleWake(date)
            publishSoon()
        }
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
    func heldBack(_ f: FolderMapping, now: Date, initialDone: Bool? = nil) -> Date? {
        guard let until = churn[f.id]?.heldUntil(now: now), !manualSync.contains(f.id) else { return nil }
        return (initialDone ?? store.stats(folderID: f.id).initialDone) ? until : nil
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
        ScopeIndex(scopes).remaining(dirty)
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
            if full, outcome.fullScan != nil, outcome.heldDeletion == nil, outcome.deleted == 0, config.foldersUnderReview?.contains(f.id) == true {
                // A complete pass found nothing to delete: the restored configuration matches this mirror.
                config.foldersUnderReview?.removeAll { $0 == f.id }
                restoredFolders.remove(f.id)
                persistCurrentConfig()
                store.tech(.info, "safety", "deletion review of \(f.displayName) ended: full pass needed no deletion")
            }
            if full {
                rt.verified = outcome.fullScan != nil && outcome.heldDeletion == nil && !outcome.destinationReplaced
                if let scan = outcome.fullScan { stats.fileCount = scan.files; stats.totalBytes = scan.bytes }
                if let allocated = outcome.fullScanAllocated {
                    store.setMeta(Self.allocatedKey(f.id), String(allocated))
                    store.setMeta(Self.copiedKey(f.id), nil)
                }
                if firstCopy, rt.verified, store.meta(Self.auditDoneKey(f.id)) == nil {
                    // Just written: the first content check is due a week from now, like the others.
                    store.setMeta(Self.auditDoneKey(f.id), String(Date().timeIntervalSince1970))
                }
                if firstCopy && rt.verified {
                    stats.initialDone = true
                    let details = outcome.failures == 0 ? "\(stats.fileCount) arquivos." : "Alguns itens estão pendentes."
                    store.record(ActivityEntry(kind: .syncCompleted, result: .completed, folderID: f.id, folderName: f.displayName,
                                               message: "Primeira cópia de \(f.displayName) concluída. \(details)", durationMs: outcome.durationMs))
                }
            } else if !rt.verified, rt.held == nil, outcome.resolvedIssues > 0 {
                // Recover the inventory once the unreadable subtree becomes accessible again.
                rt.needsFull = true
            }
            if rt.verified && outcome.failures == 0 && outcome.heldDeletion == nil {
                stats.lastSuccess = Date()
            }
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
            let stillDue = store.dueIssues(limit: SyncScheduler.retryLimit, folders: [f.id]).filter { retryingIssues.contains($0.relativePath) }
            for issue in stillDue { store.postponeIssue(issue) }
            if !stillDue.isEmpty { store.tech(.warning, "schedule", "postponed \(stillDue.count) issue(s) not settled by their retry job") }
            retryingIssues.removeAll()
        }
        notifyAttentionIfNeeded()
        publishSoon()
        kick()
    }

    func handleGlobalFailure(_ failure: SyncFailure) {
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

    /// The current job returned. If it had been stuck (another abandoned job blocking a new abandonment),
    /// the device is checked again now that the worker is free.
    func afterJobReturned() {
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
    func returnedAbandoned(_ gen: Int) {
        store.tech(.warning, "job", "ignored result of abandoned job #\(gen)")
        if abandonedJobs.remove(gen) != nil, waitingForStuckWorker, abandonedJobs.isEmpty {
            waitingForStuckWorker = false
            store.tech(.info, "health", "abandoned worker returned")
            // If the current job is still stuck, the health monitor can now give it up (one abandoned at a time).
            if job == nil, case .problem(.notResponding) = device { validateDevice(reason: "worker returned") }
        }
    }
}
