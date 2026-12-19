import Foundation
import os

// Health monitor, notifications and the published snapshot.

extension MirrorService {
    // MARK: - Health

    func startHealthTimer() {
        let t = DispatchSource.makeTimerSource(queue: control)
        t.schedule(deadline: .now() + env.healthInterval, repeating: env.healthInterval, leeway: .seconds(5))
        t.setEventHandler { [weak self] in self?.healthTick() }
        t.resume()
        healthTimer = t
    }

    /// Free space and other live values of the destination volume, read through the gate.
    @discardableResult
    func refreshLiveVolume() -> VolumeInfo? {
        guard let path = currentVolume?.path else { return nil }
        guard let v = gate.run({ VolumeInspector.inspect(path: path) }) else { deviceNotResponding("volume info"); return nil }
        if let v { liveVolume = v; liveVolume?.name = currentVolume?.name ?? v.name }
        return v
    }

    private func healthTick() {
        let now = Date()
        // This timer only fires while the Mac is awake: if the wake notification was missed, recover.
        if sleeping, let since = sleepingSince, now.timeIntervalSince(since) > 120 {
            store.tech(.warning, "health", "wake notification missed; resuming")
            sleeping = false
            sleepingSince = nil
            for id in runtime.keys { runtime[id]?.needsFull = true }
            validateDevice(reason: "missed wake")
        }
        // The device state must not depend only on system notifications, which can be missed.
        switch device {
        case .ready(let ctx):
            // Through the gate: a disk that stopped responding is noticed here (and the job cancelled),
            // without ever holding the control queue for long.
            let checkRoot = job == nil
            guard let alive = gate.run({ () -> (Bool, VolumeInfo?) in
                let ok = !checkRoot || DestinationGuard.isRootAlive(ctx)
                return (ok, ok ? VolumeInspector.inspect(path: ctx.volumePath) : nil)
            }) else { deviceNotResponding("health check"); break }
            if let live = alive.1 { liveVolume = live; liveVolume?.name = currentVolume?.name ?? live.name }
            if !alive.0 {
                store.tech(.warning, "health", "device root no longer reachable; re-validating")
                validateDevice(reason: "health check")
            }
        case .disconnected, .problem:
            if config.destination != nil, deviceRetryAt == nil, now.timeIntervalSince(lastDeviceRecheck) >= env.healthInterval * 2 {
                lastDeviceRecheck = now
                validateDevice(reason: "periodic check")
            }
        case .notConfigured:
            break
        }
        let p = progress.snapshot
        // Work held back by a folder changing continuously is scheduled, not stuck.
        let schedulable = runtime.filter { id, _ in config.folders.first { $0.id == id }.map { heldBack($0, now: now) == nil } ?? true }.values
        let pendingSince = schedulable.compactMap(\.firstDirtyAt).min()
        let hasWork = schedulable.contains { $0.needsFull || !$0.dirty.isEmpty }
        let input = HealthMonitor.Input(jobRunning: job != nil, lastProgressAt: job == nil ? nil : max(p.lastProgressAt, job!.startedAt),
                                        stallCancelRequestedAt: job?.stallCancelRequestedAt, schedulableWork: hasWork,
                                        workPendingSince: pendingSince, canRun: canRun,
                                        watcherExpected: env.watchFiles && !config.folders.isEmpty, watcherRunning: watcher?.isRunning ?? false)
        for action in HealthMonitor.evaluate(input, limits: env.healthLimits, now: now) {
            switch action {
            case .cancelStalledJob:
                store.tech(.warning, "health", "job #\(job!.generation) without progress for \(Int(env.healthLimits.stallTimeout))s: cancelling")
                job?.stallCancelRequestedAt = now
                job?.cancel.cancel(.stalled)
            case .abandonWorker:
                guard let j = job else { break }
                // At most one abandoned worker at a time: if an earlier one is still stuck in the system, do not
                // start another thread that would likely get stuck the same way. Wait, and say so.
                if !abandonedJobs.isEmpty {
                    if !waitingForStuckWorker {
                        waitingForStuckWorker = true
                        store.tech(.error, "health", "job #\(j.generation) stuck while job(s) \(abandonedJobs.sorted()) still stuck: not abandoning again")
                        device = .problem(.notResponding)
                        store.record(ActivityEntry(kind: .failed, result: .failed, message: DestinationProblem.notResponding.message))
                        notify(id: "device-notResponding", title: "Atenção ao dispositivo", body: DestinationProblem.notResponding.message)
                        publishSoon()
                    }
                    break
                }
                store.tech(.error, "health", "job #\(j.generation) did not stop; abandoning worker and revalidating device")
                abandonedJobs.insert(j.generation)
                auditBase[j.generation] = nil
                job = nil
                worker = DispatchQueue(label: "mirror.worker.\(generation)", qos: .utility)
                runtime[j.folderID]?.needsFull = true
                progress.reset()
                // Identity and reachability are checked again (through the gate) before anything else runs.
                validateDevice(reason: "health")
            case .kickScheduler:
                store.tech(.warning, "health", "pending work not scheduled; kicking")
                kick()
            case .restartWatcher:
                store.tech(.warning, "health", "file watcher not running; restarting")
                watcher?.stop()
                restartWatcher()
                for id in runtime.keys { runtime[id]?.needsFull = true }
            }
        }

        // Out of space: retry when space was freed or every 5 minutes.
        if let at = spaceExhaustedAt {
            let available = refreshLiveVolume()?.availableCapacity ?? 0
            if available > spaceAtExhaustion + (64 << 20) || now.timeIntervalSince(at) > 300 {
                spaceExhaustedAt = nil
                for id in runtime.keys { runtime[id]?.needsFull = true }
            }
        }
        // Periodic reconciliation.
        if now.timeIntervalSince(lastReconcileAt) >= Double(preferences.reconcileIntervalMinutes) * 60 {
            lastReconcileAt = now
            store.tech(.info, "schedule", "periodic reconciliation")
            for f in config.folders { runtime[f.id]?.needsFull = true }
        }
        // Retention, daily.
        if now.timeIntervalSince(lastRetentionAt) > 86400 {
            lastRetentionAt = now
            let removed = store.applyRetention(activityDays: preferences.activityRetentionDays)
            store.tech(.info, "retention", "removed \(removed) old log rows")
        }
        notifyAttentionIfNeeded()
        kick()
        publishSoon()
    }

    // MARK: - Notifications

    func notify(id: String, title: String, body: String, force: Bool = false) {
        guard preferences.notificationsEnabled, let notifier else { return }
        if !force, let last = lastNotified[id], Date().timeIntervalSince(last) < 3600 { return }
        lastNotified[id] = Date()
        notifier.notify(id: id, title: title, body: body)
    }

    func notifyAttentionIfNeeded() {
        let attention = store.issues(limit: 5000).filter(\.needsAttention)
        let fresh = attention.filter { !notifiedIssues.contains($0.id) }
        notifiedIssues = notifiedIssues.intersection(Set(attention.map(\.id)))
        guard !fresh.isEmpty else { return }
        fresh.forEach { notifiedIssues.insert($0.id) }
        let body = fresh.count == 1
            ? "\(RelPath.name(fresh[0].relativePath)): \(fresh[0].displayMessage) Os demais arquivos continuam sendo sincronizados."
            : "\(fresh.count) itens precisam da sua atenção. Os demais arquivos continuam sendo sincronizados."
        notify(id: "attention", title: "Alguns arquivos precisam da sua atenção", body: body)
    }

    // MARK: - Snapshot

    func publishSoon() {
        guard !publishScheduled, onSnapshot != nil else { return }
        publishScheduled = true
        control.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self else { return }
            self.publishScheduled = false
            let snap = self.buildSnapshot()
            self.onSnapshot?(snap)
            if self.job != nil, self.interfaceVisible { self.control.asyncAfter(deadline: .now() + 0.25) { [weak self] in self?.publishSoon() } }
        }
    }

    func buildSnapshot() -> StatusSnapshot {
        // Bounded: the UI shows at most this many items; counts come from the full table.
        let issues = store.issues(limit: 1000)
        let issuesByFolder = Dictionary(grouping: issues, by: \.folderID)
        let issueCounts = store.issueCounts()
        var folders: [FolderSnapshot] = []
        var lastSuccess: Date?
        var syncedFiles = 0
        let ready: DestinationContext? = { if case .ready(let c) = device { return c }; return nil }()

        for f in config.folders {
            let rt = runtime[f.id] ?? FolderRuntime()
            let stats = store.stats(folderID: f.id)
            let fIssues = issuesByFolder[f.id] ?? []
            if let d = stats.lastSuccess { lastSuccess = max(lastSuccess ?? d, d) }
            syncedFiles += stats.fileCount
            var status: FolderStatus
            var detail: String?
            let running = job?.folderID == f.id && job?.isAudit == false
            if f.isAwaitingAuthorization { status = .awaitingAuthorization; detail = "Escolha onde ela fica neste dispositivo. Nada é copiado para ele antes disso." }
            else if f.isPaused { status = .paused }
            else if rt.held != nil { status = .needsConfirmation; detail = "\(rt.held!.count) exclusões aguardam confirmação." }
            else if let p = rt.sourceProblem { status = .sourceUnavailable; detail = p.message }
            else if rt.destinationReplaced { status = .attention; detail = "A pasta de destino tem arquivos que não foram copiados pelo Mirror. Nada foi alterado nela." }
            else if ready == nil { status = .waitingDevice }
            else if running { status = stats.initialDone ? .syncing : .initialCopy }
            else if let until = heldBack(f, now: Date()) {
                status = .changing
                detail = "Está sendo alterada sem parar, por isso não está sendo sincronizada. Será sincronizada quando as alterações pararem. Próxima verificação às \(Self.clock(until))."
            }
            else if rt.needsFull || !rt.dirty.isEmpty || !rt.verified { status = .pending }
            else if fIssues.contains(where: \.needsAttention) { status = .attention; detail = "\(fIssues.filter(\.needsAttention).count) item(ns) precisam de atenção." }
            else if fIssues.contains(where: { $0.kind == .busy }) { status = .waitingFile; detail = "Aguardando o arquivo terminar de ser salvo." }
            else if !fIssues.isEmpty { status = .partial; detail = "\(issueCounts[f.id] ?? fIssues.count) item(ns) pendente(s)." }
            else { status = .synced }
            if !f.isPaused, status != .attention, status != .sourceUnavailable, status != .needsConfirmation,
               fIssues.contains(where: \.needsAttention), status == .synced { status = .attention }
            let relative = config.destination.map { f.relativeDestination(rootName: $0.rootName) } ?? f.destinationName
            let volumeShown = currentVolume?.path ?? config.destination.map { "/Volumes/\($0.volumeName)" }
            var snap = FolderSnapshot(
                id: f.id, name: f.displayName, sourcePath: f.sourcePath,
                // A folder not authorized on this device has no place on it yet.
                destinationPath: f.isAwaitingAuthorization ? nil : volumeShown.map { f.mirrorsVolumeRoot == true ? $0 : $0 + "/" + relative },
                exclusions: f.exclusions, status: status, statusDetail: detail, fileCount: stats.fileCount, totalBytes: stats.totalBytes,
                lastSuccess: stats.lastSuccess, initialDone: stats.initialDone, isPaused: f.isPaused, issueCount: issueCounts[f.id] ?? fIssues.count,
                heldDeletion: rt.held, sourceReplaced: rt.sourceProblem?.detail.contains("replaced") ?? false)
            snap.relativeDestination = relative
            snap.mirrorsVolumeRoot = f.mirrorsVolumeRoot == true
            snap.destinationReplaced = rt.destinationReplaced
            snap.destinationEstimate = store.meta(Self.allocatedKey(f.id)).flatMap(Int64.init)
            folders.append(snap)
        }

        // Overall status: the most urgent condition wins. "Synced" only when nothing at all is pending.
        var overall: OverallStatus
        var message: String
        let active = config.folders.filter { !$0.isPaused }
        let statuses = folders.filter { !$0.isPaused }.map(\.status)
        if config.destination == nil {
            overall = .notConfigured; message = "Conecte um dispositivo externo e escolha-o como destino."
        } else if case .problem(let p) = device {
            overall = (p == .foreignMirror || p == .identityUncertain) ? .critical : .attention; message = p.message
        } else if case .disconnected = device {
            overall = .waitingDevice
            message = ejected ? "Dispositivo ejetado. Reconecte o dispositivo para voltar a usá-lo no Mirror."
                              : "Dispositivo desconectado. A sincronização será retomada automaticamente quando ele for reconectado."
        } else if preferences.paused {
            overall = .paused; message = "Nenhuma alteração será copiada até você retomar."
        } else if spaceExhaustedAt != nil {
            overall = .attention; message = "O dispositivo está sem espaço disponível."
        } else if config.folders.isEmpty {
            overall = .noFolders; message = "Adicione as pastas que deseja espelhar."
        } else if statuses.contains(.needsConfirmation) {
            let review = folders.contains { $0.status == .needsConfirmation && config.foldersUnderReview?.contains($0.id) == true }
            overall = .attention
            message = review ? "Exclusões aguardam sua confirmação: a configuração do Mirror foi restaurada de uma cópia de segurança."
                             : "Exclusões em grande quantidade aguardam sua confirmação."
        } else if statuses.contains(.awaitingAuthorization) {
            overall = .attention; message = "Autorize as pastas neste dispositivo: nada é copiado para ele antes disso."
        } else if statuses.contains(.sourceUnavailable) {
            overall = .attention; message = "Uma pasta de origem não está acessível. Nenhuma cópia foi apagada."
        } else if statuses.contains(.attention) {
            overall = .attention; message = "Alguns arquivos precisam da sua atenção. Os demais continuam sendo sincronizados."
        } else if statuses.contains(.initialCopy) {
            overall = .initialCopy; message = "Copiando os arquivos pela primeira vez."
        } else if statuses.contains(.syncing) {
            overall = .syncing; message = "Copiando alterações para o dispositivo."
        } else if statuses.contains(.pending) {
            overall = .preparing; message = "Verificando as pastas."
        } else if statuses.contains(.changing) {
            overall = .changing; message = Self.changingMessage(folders.filter { $0.status == .changing && !$0.isPaused }.map(\.name))
        } else if statuses.contains(.waitingFile) {
            overall = .waitingFile; message = "Aguardando o arquivo terminar de ser salvo."
        } else if statuses.contains(.partial) {
            overall = .partial; message = "Alguns arquivos estão temporariamente indisponíveis. Tentaremos novamente."
        } else if active.isEmpty {
            overall = .paused; message = "Todas as pastas estão pausadas."
        } else {
            overall = .synced; message = "Seus arquivos estão espelhados no dispositivo."
        }

        var prog: ProgressSnapshot?
        if let j = job {
            let p = progress.snapshot
            prog = ProgressSnapshot(folderName: config.folders.first { $0.id == j.folderID }?.displayName, phase: p.phase,
                                    currentItem: p.currentItem,
                                    currentItemFraction: p.currentItemBytes > 0 ? Double(p.currentItemCopied) / Double(p.currentItemBytes) : nil,
                                    itemsDone: p.itemsDone, bytesDone: p.bytesDone)
            prog?.bytesInFlight = p.currentItemCopied
        }
        let deviceSnap = config.destination.map { d in
            var snap = DeviceSnapshot(name: d.volumeName, isConnected: ready != nil, volume: ready != nil ? (liveVolume ?? currentVolume) : currentVolume,
                                      problem: { if case .problem(let p) = device { return p }; return nil }(), rootPath: ready?.rootPath)
            snap.defaultFolder = d.defaultBase
            snap.rootName = d.rootName
            if ready != nil, let vol = liveVolume ?? currentVolume { snap.storage = storageSummary(vol, folders: folders) }
            return snap
        }
        let pending = runtime.values.reduce(0) { $0 + $1.dirty.count } + issues.filter { !$0.needsAttention }.count
        var snapshot = StatusSnapshot(overall: overall, message: message, device: deviceSnap, folders: folders, issues: issues,
                              progress: prog, lastSuccessfulSync: lastSuccess, pendingOperations: pending, isPaused: preferences.paused,
                              syncedFileCount: syncedFiles, availableVolumes: volumes, spaceExhausted: spaceExhaustedAt != nil,
                              auditRunning: job?.isAudit == true || runtime.values.contains { $0.auditRequested }, lastAudit: preferences.lastAudit, startupWarning: startupWarning)
        snapshot.deviceEjected = ejected && device == .disconnected
        return snapshot
    }
}
