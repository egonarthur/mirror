import Foundation
import os

/// Orchestrates everything. All mutable state lives on the serial `control` queue; all file I/O
/// of sync jobs runs on the serial `worker` queue (one job at a time on the destination).
public final class MirrorService: @unchecked Sendable {
    public struct Environment: @unchecked Sendable {
        public var supportDirectory: URL
        public var preferences: Preferences
        public var observeSystemEvents: Bool
        /// Be told by Disk Arbitration before the destination is unmounted, to release it first (default: same as
        /// `observeSystemEvents`).
        public var approveUnmounts: Bool
        public var watchFiles: Bool
        public var volumes: @Sendable () -> [VolumeInfo]
        /// Quiet period after the last event before a folder is synced.
        public var debounce: TimeInterval
        /// Maximum delay under a continuous stream of events.
        public var maxDebounce: TimeInterval
        public var healthInterval: TimeInterval
        /// Longest the control queue waits for one device call (disk inspection, marker). Above the time a
        /// sleeping hard disk needs to spin up.
        public var deviceTimeout: TimeInterval
        public var healthLimits: HealthMonitor.Limits
        /// When a folder counts as being changed continuously, and how long its syncs may wait (1.5.0).
        public var churnLimits: ChurnMonitor.Limits = .standard

        public init(supportDirectory: URL, preferences: Preferences = Preferences(), observeSystemEvents: Bool = true,
                    watchFiles: Bool = true, volumes: @escaping @Sendable () -> [VolumeInfo] = { VolumeInspector.externalVolumes() },
                    debounce: TimeInterval = 2, maxDebounce: TimeInterval = 10, healthInterval: TimeInterval = 30,
                    deviceTimeout: TimeInterval = 30, healthLimits: HealthMonitor.Limits = .standard, approveUnmounts: Bool? = nil) {
            self.supportDirectory = supportDirectory
            self.preferences = preferences
            self.observeSystemEvents = observeSystemEvents
            self.approveUnmounts = approveUnmounts ?? observeSystemEvents
            self.watchFiles = watchFiles
            self.volumes = volumes
            self.debounce = debounce
            self.maxDebounce = maxDebounce
            self.healthInterval = healthInterval
            self.deviceTimeout = deviceTimeout
            self.healthLimits = healthLimits
        }

        public static var standard: Environment {
            let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Mirror")
            return Environment(supportDirectory: dir)
        }
    }

    private struct FolderRuntime {
        var dirty = Set<SyncScope>()
        var needsFull = true
        var firstDirtyAt: Date?
        var lastEventAt: Date?
        var sourceProblem: SyncFailure?
        var sourceRetryAt: Date?
        var held: HeldDeletion?
        var approvedDeletions = 0
        var verified = false
        /// Asked to verify its content (integrity audit) in the current round.
        var auditRequested = false
        /// The destination directory was replaced by another one holding files: nothing is done until the user decides.
        var destinationReplaced = false
        /// Previous copy to reuse (APFS clone) by the next full pass after the destination changed.
        var cloneFrom: String?
    }

    private enum JobKind { case sync(scopes: [SyncScope], full: Bool), audit }

    private struct RunningJob {
        var folderID: UUID
        var kind: JobKind
        var cancel: CancellationToken
        /// Audits only: asks the audit to stop at the end of the current file (sync work is waiting).
        var yield: CancellationToken
        var generation: Int
        var startedAt: Date
        var stallCancelRequestedAt: Date?
        var isAudit: Bool { if case .audit = kind { return true }; return false }
    }

    public let store: MirrorStore
    public let preferences: Preferences
    private let env: Environment
    private let configStore: ConfigStore
    private let control = DispatchQueue(label: "mirror.control", qos: .utility)
    private var worker = DispatchQueue(label: "mirror.worker", qos: .utility)
    private let progress = JobProgress()
    /// Folders changed continuously on a large scale (control queue only).
    private var churn: [UUID: ChurnMonitor] = [:]
    /// Folders the user asked to sync now: not held back once, even while changing continuously.
    private var manualSync = Set<UUID>()

    // State (control queue only).
    private var config = AppConfig()
    private var runtime: [UUID: FolderRuntime] = [:]
    private var device: DeviceState = .notConfigured {
        didSet {
            if case .ready(let c) = device { readyVolumePath.withLock { $0 = c.volumePath } } else { readyVolumePath.withLock { $0 = nil } }
            if case .disconnected = device {} else { ejected = false }
        }
    }
    /// Mount path of the destination while it is ready, readable without the control queue (unmount approval).
    private let readyVolumePath = OSAllocatedUnfairLock<String?>(initialState: nil)
    /// The device left because the user ejected it (not unplugged, not failed). Only meaningful while disconnected.
    private var ejected = false
    private var unmountApproval: UnmountApproval?
    public var onEjectDenied: (@Sendable (String) -> Void)?
    private var currentVolume: VolumeInfo?
    private var volumes: [VolumeInfo] = []
    private var job: RunningJob? { didSet { updateActivityAssertion() } }
    /// Cancellation token of the running job, readable without the control queue (used by `stop()`).
    private let runningCancel = OSAllocatedUnfairLock<CancellationToken?>(initialState: nil)
    /// Declared to the system while work runs or is pending (see `needsActivity`), so that App Nap does not delay
    /// copies or their timers when no window is visible.
    private var activity: NSObjectProtocol?
    private var generation = 0
    /// Jobs given up by the health monitor that have not returned yet (at most one: see `abandonWorker`).
    private var abandonedJobs = Set<Int>()
    private var waitingForStuckWorker = false
    /// Every device call made from the control queue goes through this gate (bounded wait, see `DeviceGate`).
    private let gate: DeviceGate
    /// Last known state of the destination volume (free space), refreshed through the gate; never read live
    /// while building a snapshot.
    private var liveVolume: VolumeInfo?
    private var sleeping = false
    private var sleepingSince: Date?
    private var shuttingDown = false
    private var started = false
    private var spaceExhaustedAt: Date?
    private var spaceAtExhaustion: Int64 = 0
    private var lostBackoff: TimeInterval = 0
    private var deviceRetryAt: Date?
    private var lastReconcileAt = Date()
    private var lastRetentionAt = Date.distantPast
    private var lastDeviceRecheck = Date.distantPast
    /// Readable from any thread without touching the control queue (the UI must never wait for it).
    private let policyMirror = OSAllocatedUnfairLock(initialState: MassDeletionPolicy.default)
    /// Issues that were due when the current retry job started (progress guarantee).
    private var retryingIssues = Set<String>()
    private var notifiedIssues = Set<String>()
    private var lastNotified: [String: Date] = [:]
    private var startupWarning: String?
    private var watcher: FSEventsWatcher?
    private var systemMonitor: SystemEventsMonitor?
    private var healthTimer: DispatchSourceTimer?
    private var wakeTimer: DispatchSourceTimer?
    private var wakeAt: Date?
    private var publishScheduled = false
    /// Whether any interface is on screen (main window or menu bar panel). When nothing is visible, the
    /// 4×/s progress refresh during jobs stops; state changes and the 30 s heartbeat are still published
    /// (the menu bar icon and the liveness check depend on them). Engine behavior does not depend on it.
    private var interfaceVisible = true

    private let storeWarning: String?

    /// Opens the local database. A database that cannot be opened or fails its integrity check is kept
    /// aside (never deleted) and a new one is created: mirroring does not depend on the history.
    static func openStore(in dir: URL) throws -> (MirrorStore, String?) {
        let path = dir.appendingPathComponent("mirror.sqlite").path
        if let s = try? MirrorStore(path: path), s.isHealthy() { return (s, nil) }
        let stamp = Int(Date().timeIntervalSince1970)
        let fm = FileManager.default
        for suffix in ["", "-wal", "-shm"] where fm.fileExists(atPath: path + suffix) {
            try? fm.moveItem(atPath: path + suffix, toPath: dir.appendingPathComponent("mirror.unreadable-\(stamp).sqlite\(suffix)").path)
        }
        let s = try MirrorStore(path: path)
        return (s, "O histórico local estava danificado e foi reiniciado. O arquivo anterior foi preservado (mirror.unreadable-\(stamp).sqlite). O espelhamento não foi afetado.")
    }

    public var onSnapshot: (@Sendable (StatusSnapshot) -> Void)?
    public var notifier: MirrorNotifier?

    public init(environment: Environment = .standard) throws {
        env = environment
        preferences = environment.preferences
        try FileManager.default.createDirectory(at: environment.supportDirectory, withIntermediateDirectories: true)
        let (s, warning) = try Self.openStore(in: environment.supportDirectory)
        store = s
        storeWarning = warning
        configStore = ConfigStore(directory: environment.supportDirectory)
        gate = DeviceGate(timeout: environment.deviceTimeout)
        gate.onRecovered = { [weak self] in
            guard let self else { return }
            self.control.async {
                self.store.tech(.info, "device", "disk responding again")
                self.validateDevice(reason: "disk responding again")
            }
        }
    }

    // MARK: - Lifecycle

    public func start() {
        control.async { [self] in
            guard !started else { return }
            started = true
            let (cfg, warning, restored) = configStore.load()
            config = cfg
            policyMirror.withLock { $0 = cfg.massDeletion }
            startupWarning = [warning, storeWarning].compactMap { $0 }.joined(separator: " ").nilIfEmpty
            if let warning { store.tech(.warning, "config", warning) }
            if let storeWarning { store.tech(.error, "store", storeWarning) }
            if restored, !config.folders.isEmpty {
                // The backup may be one change behind (mapping, exclusions, removed folder): copies go on,
                // deletions wait until each folder is shown to match its mirror or the user confirms.
                config.foldersUnderReview = Array(Set((config.foldersUnderReview ?? []) + config.folders.map(\.id)))
                try? saveConfig()
                store.tech(.warning, "safety", "configuration restored from backup: deletions held for review in \(config.folders.count) folder(s)")
            }
            if storeWarning != nil {
                // The history was lost: nothing tells whether a first copy finished, so none is announced as such.
                for f in config.folders { var st = store.stats(folderID: f.id); st.initialDone = true; store.saveStats(folderID: f.id, st) }
            }
            for f in config.folders { runtime[f.id] = FolderRuntime() }
            store.tech(.info, "service", "start: \(config.folders.count) folders, destination=\(config.destination?.volumeName ?? "none")")
            store.applyRetention(activityDays: preferences.activityRetentionDays)
            lastRetentionAt = Date()
            if env.observeSystemEvents {
                let monitor = SystemEventsMonitor { [weak self] event in
                    guard let self else { return }
                    self.control.async { self.handle(event) }
                }
                monitor.start()
                systemMonitor = monitor
            }
            if env.approveUnmounts {
                let approval = UnmountApproval { [weak self] path in self?.unmountRequested(path) }
                approval.start()
                unmountApproval = approval
            }
            restartWatcher()
            startHealthTimer()
            validateDevice(reason: "launch")
        }
    }

    /// Stops cleanly: cancels the running job (the previous copy of a file is always preserved),
    /// waits briefly for the worker and flushes the logs. Never waits without a limit: even with the
    /// control queue or the worker stuck in a system call, it returns within a few seconds so that the
    /// app can quit.
    public func stop() {
        // Directly, without the control queue: a copy in progress stops at its next callback.
        runningCancel.withLock { $0 }?.cancel(.shutdown)
        unmountApproval?.stop()
        let stopped = DispatchSemaphore(value: 0)
        let workerBox = OSAllocatedUnfairLock<DispatchQueue?>(initialState: nil)
        control.async { [self] in
            shuttingDown = true
            job?.cancel.cancel(.shutdown)
            healthTimer?.cancel()
            wakeTimer?.cancel()
            watcher?.stop()
            systemMonitor?.stop()
            workerBox.withLock { $0 = worker }
            stopped.signal()
        }
        if stopped.wait(timeout: .now() + 3) == .success, let w = workerBox.withLock({ $0 }) {
            let done = DispatchSemaphore(value: 0)
            w.async { done.signal() }
            if done.wait(timeout: .now() + 5) == .timedOut { store.tech(.warning, "service", "stop: worker still busy; exiting anyway") }
        } else {
            store.tech(.error, "service", "stop: control queue busy; exiting without waiting")
        }
        store.tech(.info, "service", "stop")
        store.flush()
    }

    /// Prevents App Nap only while a job runs (idle, the app may be throttled like any background app).
    /// Idle system sleep is still allowed: sleeping cancels the job and it resumes on wake.
    /// App Nap (macOS slows down apps without a visible window) delays timers by minutes. The quiet-period
    /// and retry timers must fire on time, so the app declares activity while work runs **or is pending and
    /// runnable**: changes waiting for their quiet period, a full pass due, or a retry due within 2 minutes.
    /// With nothing pending the app may nap; a new file event wakes it (1.0.3).
    static func needsActivity(jobRunning: Bool, canRun: Bool, pendingWork: Bool, nextWake: Date?, now: Date = Date()) -> Bool {
        if jobRunning { return true }
        guard canRun else { return false }
        if pendingWork { return true }
        if let w = nextWake, w.timeIntervalSince(now) < 120 { return true }
        return false
    }

    private func updateActivityAssertion() {
        runningCancel.withLock { $0 = job?.cancel }
        let now = Date()
        let pending = runtime.contains { id, rt in
            guard !rt.dirty.isEmpty || rt.needsFull else { return false }
            // Held back by continuous changes: the wake timer covers it (the app may nap until then).
            return config.folders.first { $0.id == id }.map { heldBack($0, now: now) == nil } ?? true
        }
        let needed = Self.needsActivity(jobRunning: job != nil, canRun: canRun, pendingWork: pending, nextWake: wakeAt)
        if needed, activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiatedAllowingIdleSystemSleep], reason: "Espelhando arquivos")
        } else if !needed, let a = activity {
            ProcessInfo.processInfo.endActivity(a)
            activity = nil
        }
    }

    /// A device call did not return in time (or an earlier one is still stuck): treat the device as
    /// unavailable until the call returns. Nothing is written or deleted meanwhile.
    private func deviceNotResponding(_ context: String) {
        dispatchPrecondition(condition: .onQueue(control))
        job?.cancel.cancel(.deviceRemoving)
        if device != .problem(.notResponding) {
            store.tech(.error, "device", "disk call did not return within \(Int(env.deviceTimeout))s (\(context)); waiting for it")
            store.record(ActivityEntry(kind: .failed, result: .failed, message: DestinationProblem.notResponding.message))
            notify(id: "device-notResponding", title: "Atenção ao dispositivo", body: DestinationProblem.notResponding.message)
        }
        device = .problem(.notResponding)
        publishSoon()
    }

    // MARK: - Commands

    public func chooseDestination(_ volume: VolumeInfo, completion: @escaping @Sendable (String?) -> Void) {
        control.async { [self] in
            do {
                guard let prepared = gate.run({ Result { try DestinationValidator.prepare(volume: volume) } }) else {
                    deviceNotResponding("prepare")
                    completion("O dispositivo não está respondendo. Tente novamente em alguns instantes.")
                    return
                }
                let (newDest, marker) = try prepared.get()
                let changedDevice = config.destination.map { $0.volumeUUID != newDest.volumeUUID || $0.token != newDest.token } ?? true
                job?.cancel.cancel(.configurationChanged)
                config.destination = newDest
                if changedDevice {
                    for f in config.folders {
                        var s = store.stats(folderID: f.id)
                        s.initialDone = false
                        store.saveStats(folderID: f.id, s)
                        // Space figures belong to the previous device.
                        store.setMeta(Self.allocatedKey(f.id), nil)
                        store.setMeta(Self.copiedKey(f.id), nil)
                        guard let i = config.folders.firstIndex(where: { $0.id == f.id }) else { continue }
                        // Reuse the places already registered on this device for the same folders. A folder never
                        // registered there goes to the new device's Mirror folder: a custom place chosen on another
                        // device means nothing here.
                        // Each device has its own authorized associations: a folder already registered on this
                        // device (by this configuration) keeps its place there; any other one waits for the
                        // user to choose its destination on this device. Choosing a device never starts copying
                        // folders onto it by itself.
                        if let entry = marker.folders.first(where: { $0.id == f.id }) {
                            config.folders[i].destinationName = entry.destinationName
                            config.folders[i].destinationPath = entry.destinationPath
                            config.folders[i].destinationStamp = entry.destinationStamp
                            config.folders[i].mirrorsVolumeRoot = entry.mirrorsVolumeRoot
                            config.folders[i].awaitingAuthorization = nil
                        } else {
                            config.folders[i].destinationPath = nil
                            config.folders[i].destinationStamp = nil
                            config.folders[i].mirrorsVolumeRoot = nil
                            config.folders[i].awaitingAuthorization = true
                        }
                        runtime[f.id]?.cloneFrom = nil
                        runtime[f.id]?.destinationReplaced = false
                    }
                }
                try saveConfig()
                device = .notConfigured
                store.record(ActivityEntry(kind: .info, result: .info, message: "\(newDest.volumeName) foi definido como dispositivo de destino."))
                store.tech(.info, "device", "destination set: uuid=\(newDest.volumeUUID ?? "none") root=\(newDest.rootName) fs=\(newDest.fileSystem)")
                validateDevice(reason: "destination chosen")
                completion(nil)
            } catch {
                store.tech(.error, "device", "prepare failed: \(error)")
                completion((error as? DestinationSetupError)?.message ?? "Não foi possível preparar o dispositivo.")
            }
        }
    }

    public func forgetDestination() {
        control.async { [self] in
            job?.cancel.cancel(.configurationChanged)
            let name = config.destination?.volumeName ?? "Dispositivo"
            config.destination = nil
            try? saveConfig()
            device = .notConfigured
            currentVolume = nil
            store.record(ActivityEntry(kind: .info, result: .info, message: "\(name) deixou de ser o destino. Os arquivos no dispositivo foram mantidos."))
            publishSoon()
        }
    }

    /// Recreates the mirror area on the configured device when it went missing (user consent).
    public func recreateMirrorOnDevice() {
        control.async { [self] in
            guard let dest = config.destination, case .problem(.markerMissing) = device, let vol = currentVolume else { return }
            do {
                guard let prepared = gate.run({ Result { try DestinationValidator.prepare(volume: vol, reuseToken: dest.token) } }) else {
                    deviceNotResponding("recreate")
                    return
                }
                var (newDest, _) = try prepared.get()
                newDest.token = dest.token
                config.destination = newDest
                for f in config.folders {
                    var s = store.stats(folderID: f.id); s.initialDone = false; store.saveStats(folderID: f.id, s)
                }
                try saveConfig()
                device = .disconnected
                store.record(ActivityEntry(kind: .info, result: .info, message: "A pasta do espelho foi criada novamente em \(dest.volumeName)."))
                validateDevice(reason: "mirror recreated")
            } catch {
                store.tech(.error, "device", "recreate failed: \(error)")
            }
        }
    }

    public func addFolders(_ paths: [String], completion: @escaping @Sendable ([AddFolderResult]) -> Void) {
        control.async { [self] in
            var results: [AddFolderResult] = []
            // A default folder other than Mirror is honored only with the device present (it is validated there);
            // the copy is never put somewhere else than the user chose.
            if config.destination?.defaultFolder != nil {
                results = addRequests(paths.map { FolderRequest(path: $0) })
                afterFolderChange()
                completion(results)
                return
            }
            for p in paths { results.append(addFolder(p, adoptExisting: nil)) }
            afterFolderChange()
            completion(results)
        }
    }

    /// Answer to `needsAdoptionConsent`: reuse the existing copy (`adopt = true`) or create a separate one.
    public func resolveAdoption(path: String, adopt: Bool, completion: @escaping @Sendable (AddFolderResult) -> Void) {
        control.async { [self] in
            let r = addFolder(path, adoptExisting: adopt)
            afterFolderChange()
            completion(r)
        }
    }

    public func removeFolder(_ id: UUID) {
        control.async { [self] in
            guard let f = config.folders.first(where: { $0.id == id }) else { return }
            if job?.folderID == id { job?.cancel.cancel(.configurationChanged) }
            config.folders.removeAll { $0.id == id }
            runtime[id] = nil
            try? saveConfig()
            store.removeIssues(folderID: id)
            store.removeStats(folderID: id)
            store.setMeta(Self.auditKey(id), nil)
            store.setMeta(Self.auditDoneKey(id), nil)
            store.setMeta(Self.allocatedKey(id), nil)
            store.setMeta(Self.estimateKey(id), nil)
            store.setMeta(Self.copiedKey(id), nil)
            config.foldersUnderReview?.removeAll { $0 == id }
            if case .ready(let ctx) = device { updateMarker(ctx) }
            store.record(ActivityEntry(kind: .info, result: .info, folderID: id, folderName: f.displayName,
                                       message: "\(f.displayName) foi removida do monitoramento. A cópia no dispositivo foi mantida."))
            afterFolderChange()
        }
    }

    public func setFolderPaused(_ id: UUID, _ paused: Bool) {
        control.async { [self] in
            guard let i = config.folders.firstIndex(where: { $0.id == id }) else { return }
            config.folders[i].isPaused = paused
            try? saveConfig()
            if paused, job?.folderID == id { job?.cancel.cancel(.userPaused) }
            if !paused { runtime[id]?.needsFull = true }
            store.record(ActivityEntry(kind: .info, result: .info, folderID: id, folderName: config.folders[i].displayName,
                                       message: paused ? "Monitoramento de \(config.folders[i].displayName) pausado." : "Monitoramento de \(config.folders[i].displayName) retomado."))
            publishSoon(); kick()
        }
    }

    public func setExclusions(_ id: UUID, _ patterns: [String]) {
        control.async { [self] in
            guard let i = config.folders.firstIndex(where: { $0.id == id }) else { return }
            config.folders[i].exclusions = patterns
            try? saveConfig()
            if job?.folderID == id { job?.cancel.cancel(.configurationChanged) }
            runtime[id]?.needsFull = true
            store.tech(.info, "config", "exclusions of \(config.folders[i].displayName): \(patterns)")
            publishSoon(); kick()
        }
    }

    public func setPaused(_ paused: Bool) {
        control.async { [self] in
            guard preferences.paused != paused else { return }
            preferences.paused = paused
            if paused { job?.cancel.cancel(.userPaused) }
            else { for id in runtime.keys { runtime[id]?.needsFull = true } }
            store.record(ActivityEntry(kind: paused ? .info : .syncResumed, result: .info,
                                       message: paused ? "Sincronização pausada." : "Sincronização retomada."))
            publishSoon(); kick()
        }
    }

    /// Full reconciliation now, of one folder or all. Also clears waits after errors.
    public func syncNow(_ id: UUID? = nil) {
        control.async { [self] in
            for f in config.folders where id == nil || f.id == id {
                runtime[f.id]?.needsFull = true
                runtime[f.id]?.sourceRetryAt = nil
                manualSync.insert(f.id)
            }
            spaceExhaustedAt = nil
            deviceRetryAt = nil
            if case .ready = device {} else { validateDevice(reason: "sync now") }
            if job?.isAudit == true { job?.cancel.cancel(.superseded) }
            publishSoon(); kick()
        }
    }

    public func confirmDeletions(_ id: UUID) {
        control.async { [self] in
            guard let held = runtime[id]?.held else { return }
            runtime[id]?.held = nil
            runtime[id]?.approvedDeletions = held.count + held.count / 10 + 10
            runtime[id]?.needsFull = true
            if config.foldersUnderReview?.contains(id) == true {
                config.foldersUnderReview?.removeAll { $0 == id }
                try? saveConfig()
                store.tech(.info, "safety", "deletion review of \(id) ended: user confirmed")
            }
            let name = config.folders.first { $0.id == id }?.displayName ?? ""
            store.record(ActivityEntry(kind: .deletionConfirmed, result: .info, folderID: id, folderName: name,
                                       message: "Exclusão de \(held.count) itens no espelho de \(name) confirmada."))
            publishSoon(); kick()
        }
    }

    public func keepCopies(_ id: UUID) {
        control.async { [self] in
            guard runtime[id]?.held != nil, let i = config.folders.firstIndex(where: { $0.id == id }) else { return }
            runtime[id]?.held = nil
            config.folders[i].isPaused = true
            try? saveConfig()
            store.record(ActivityEntry(kind: .info, result: .info, folderID: id, folderName: config.folders[i].displayName,
                                       message: "As cópias foram mantidas e \(config.folders[i].displayName) foi pausada. Retome quando quiser."))
            publishSoon()
        }
    }

    /// The source root was replaced by a different folder with the same path; the user confirms it is the right one.
    public func confirmSourceReplacement(_ id: UUID) {
        control.async { [self] in
            guard let i = config.folders.firstIndex(where: { $0.id == id }) else { return }
            var st = stat()
            guard lstat(config.folders[i].sourcePath, &st) == 0 else { return }
            config.folders[i].sourceInode = UInt64(st.st_ino)
            try? saveConfig()
            runtime[id]?.sourceProblem = nil
            runtime[id]?.sourceRetryAt = nil
            runtime[id]?.needsFull = true
            publishSoon(); kick()
        }
    }

    public func setMassDeletionPolicy(_ policy: MassDeletionPolicy) {
        control.async { [self] in
            config.massDeletion = policy
            policyMirror.withLock { $0 = policy }
            try? saveConfig()
            publishSoon()
        }
    }

    public func massDeletionPolicy() -> MassDeletionPolicy { policyMirror.withLock { $0 } }

    public func runIntegrityAudit() {
        control.async { [self] in
            for f in config.folders where f.isActive { runtime[f.id]?.auditRequested = true }
            publishSoon(); kick()
        }
    }

    public func preferencesChanged() {
        control.async { [self] in publishSoon() }
    }

    /// Called by the app when its windows appear or disappear (O-1). Becoming visible publishes at once.
    public func setInterfaceVisible(_ visible: Bool) {
        control.async { [self] in
            guard interfaceVisible != visible else { return }
            interfaceVisible = visible
            store.tech(.debug, "ui", visible ? "interface visible" : "interface not visible")
            if visible { publishSoon() }
        }
    }

    public func refreshVolumes() {
        control.async { [self] in
            if case .ready = device { refreshVolumeList() } else { validateDevice(reason: "refresh") }
            publishSoon()
        }
    }

    /// Re-reads the list of external volumes through the gate.
    private func refreshVolumeList() {
        let list = env.volumes
        if let v = gate.run({ list() }) { volumes = v } else { deviceNotResponding("volume list") }
    }

    /// Delivers a system event as if it came from NSWorkspace (tests and diagnostics).
    func simulate(_ event: SystemEvent) { control.async { [self] in handle(event) } }

    /// Test hook: wait until the control queue has processed everything submitted so far.
    public func drainControl() { control.sync {} }

    /// Test/diagnostic hook: the current snapshot, built synchronously.
    public func currentSnapshot() -> StatusSnapshot { control.sync { buildSnapshot() } }

    // MARK: - Folders

    /// Checks a source folder: exists, readable, not already monitored, not inside another one, not on the device.
    private func validateSource(_ rawPath: String) -> (accepted: SourceValidator.Accepted?, problem: String?) {
        var destDevice: Int32?
        if case .ready(let ctx) = device { destDevice = ctx.deviceID }
        let accepted: SourceValidator.Accepted
        switch SourceValidator.validate(path: rawPath, existing: config.folders, destinationDevice: destDevice) {
        case .failure(let e): return (nil, e.message)
        case .success(let a): accepted = a
        }
        if let uuid = config.destination?.volumeUUID,
           let srcUUID = try? URL(fileURLWithPath: accepted.canonicalPath).resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString,
           srcUUID == uuid {
            return (nil, "A pasta está no próprio dispositivo de destino.")
        }
        return (accepted, nil)
    }

    private func addFolder(_ rawPath: String, adoptExisting: Bool?) -> AddFolderResult {
        let checked = validateSource(rawPath)
        guard let accepted = checked.accepted else { return .rejected(path: rawPath, reason: checked.problem ?? "") }

        let taken = config.folders.map(\.destinationName) + [DestinationGuard.internalDirName]
        var name = SourceValidator.uniqueDestinationName(for: accepted.canonicalPath, taken: taken)
        var reuseID: UUID?
        if case .ready(let ctx) = device {
            let rootName = config.destination?.rootName ?? "Mirror"
            let configNames = config.folders.map(\.destinationName)
            let canonical = accepted.canonicalPath
            // Device reads (marker, existing directories) through the gate.
            guard let decision = gate.run({
                Self.chooseDestinationName(ctx: ctx, rootName: rootName, canonicalPath: canonical, configNames: configNames,
                                           taken: taken, adoptExisting: adoptExisting)
            }) else {
                deviceNotResponding("add folder")
                return .rejected(path: rawPath, reason: "O dispositivo não está respondendo. Tente novamente em alguns instantes.")
            }
            switch decision {
            case .needsConsent(let existing, let count):
                return .needsAdoptionConsent(path: canonical, existingName: existing, itemCount: count)
            case .use(let n, let id):
                name = n
                reuseID = id
            }
        }
        let mapping = FolderMapping(id: reuseID ?? UUID(), sourcePath: accepted.canonicalPath, sourceInode: accepted.inode, destinationName: name)
        config.folders.append(mapping)
        runtime[mapping.id] = FolderRuntime()
        do { try saveConfig() } catch {
            config.folders.removeAll { $0.id == mapping.id }
            runtime[mapping.id] = nil
            return .rejected(path: rawPath, reason: "Não foi possível salvar a configuração.")
        }
        if case .ready(let ctx) = device { updateMarker(ctx) }
        store.record(ActivityEntry(kind: .info, result: .info, folderID: mapping.id, folderName: mapping.displayName,
                                   sourcePath: mapping.sourcePath,
                                   message: reuseID != nil ? "\(mapping.displayName) foi adicionada, reutilizando a cópia existente no dispositivo."
                                                           : "\(mapping.displayName) foi adicionada ao espelhamento."))
        return .added(name: name)
    }

    private enum NameDecision: Sendable { case needsConsent(String, Int), use(String, UUID?) }

    /// Runs on the gate's queue (device reads only). Never takes over a non-empty directory on the device
    /// that is not registered for this source; offers to reuse one that is.
    private static func chooseDestinationName(ctx: DestinationContext, rootName: String, canonicalPath: String, configNames: [String],
                                              taken initial: [String], adoptExisting: Bool?) -> NameDecision {
        var taken = initial
        var name = SourceValidator.uniqueDestinationName(for: canonicalPath, taken: taken)
        var reuseID: UUID?
        let marker = DestinationValidator.readMarker(volumePath: ctx.volumePath, rootName: rootName)
        if let previous = marker?.folders.first(where: { $0.sourcePath == canonicalPath }),
           !configNames.contains(where: { $0.lowercased() == previous.destinationName.lowercased() }),
           previous.destinationPath == nil,
           let count = nonEmptyCount(ctx.rootPath + "/" + previous.destinationName) {
            switch adoptExisting {
            case nil:
                return .needsConsent(previous.destinationName, count)
            case true?:
                name = previous.destinationName
                reuseID = previous.id
            case false?:
                taken.append(previous.destinationName)
                name = SourceValidator.uniqueDestinationName(for: canonicalPath, taken: taken)
            }
        }
        if reuseID == nil {
            while FileManager.default.fileExists(atPath: ctx.rootPath + "/" + name) {
                taken.append(name)
                name = SourceValidator.uniqueDestinationName(for: canonicalPath, taken: taken)
            }
        }
        return .use(name, reuseID)
    }

    private static func nonEmptyCount(_ path: String) -> Int? {
        guard let listing = try? TreeScanner.list(path, side: .destination), !listing.entries.isEmpty else { return nil }
        return listing.entries.count
    }

    private func afterFolderChange() {
        restartWatcher()
        publishSoon()
        kick()
    }

    /// Facts about the device collected on the gate's queue when it is validated.
    private struct DeviceFacts: Sendable {
        var volumes: [VolumeInfo]
        var validation: DestinationValidation
        /// Folders not registered in the marker whose directory on the device is not empty → new name to use.
        var renames: [UUID: String] = [:]
        /// Folders not registered in the marker.
        var unregistered: Set<UUID> = []
        var live: VolumeInfo?
    }

    /// Runs on the gate's queue. A folder whose directory exists on the device but is not registered in the
    /// marker gets a new, unused directory name: the app never adopts an unknown non-empty directory.
    private static func collectFacts(dest: DestinationConfig, volumes listVolumes: @Sendable () -> [VolumeInfo],
                                     folders: [FolderMapping]) -> DeviceFacts {
        let vols = listVolumes()
        let validation = DestinationValidator.validate(dest, among: vols)
        var facts = DeviceFacts(volumes: vols, validation: validation)
        guard case .ready(let ctx, let vol) = validation else { return facts }
        facts.live = VolumeInspector.inspect(path: vol.path)
        let marker = DestinationValidator.readMarker(volumePath: ctx.volumePath, rootName: dest.rootName)
        let registered = Set(marker?.folders.map(\.id) ?? [])
        var taken = folders.map(\.destinationName) + [DestinationGuard.internalDirName]
        for f in folders where !registered.contains(f.id) {
            facts.unregistered.insert(f.id)
            // Folders with an explicit destination are protected by their directory's stamp instead.
            guard f.destinationPath == nil, !f.isAwaitingAuthorization, nonEmptyCount(ctx.rootPath + "/" + f.destinationName) != nil else { continue }
            var name = f.destinationName
            while FileManager.default.fileExists(atPath: ctx.rootPath + "/" + name) {
                taken.append(name)
                name = SourceValidator.uniqueDestinationName(for: f.sourcePath, taken: taken)
            }
            taken.append(name)
            facts.renames[f.id] = name
        }
        return facts
    }

    private func applyRegistration(_ facts: DeviceFacts, ctx: DestinationContext) {
        var changed = !facts.unregistered.isEmpty
        for i in config.folders.indices {
            let f = config.folders[i]
            guard let name = facts.renames[f.id] else { continue }
            store.tech(.warning, "safety", "unregistered non-empty dir \(f.destinationName) on device; using \(name)")
            config.folders[i].destinationName = name
            var s = store.stats(folderID: f.id); s.initialDone = false; store.saveStats(folderID: f.id, s)
            changed = true
        }
        if changed { try? saveConfig() }
        updateMarker(ctx)
    }

    /// Registers the configured folders in the device's marker (through the gate).
    private func updateMarker(_ ctx: DestinationContext) {
        guard let dest = config.destination else { return }
        let folders = config.folders.filter { !$0.isAwaitingAuthorization }
        let result: String?? = gate.run {
            var marker = DestinationValidator.readMarker(volumePath: ctx.volumePath, rootName: dest.rootName) ?? VolumeMarker(token: dest.token)
            guard marker.token == dest.token else { return nil }
            // Keep entries of removed folders (their copies remain on the device) so they can be reused later.
            var byID = Dictionary(marker.folders.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            for f in folders {
                byID[f.id] = VolumeMarker.Folder(id: f.id, destinationName: f.destinationName, sourcePath: f.sourcePath,
                                                 destinationPath: f.destinationPath, destinationStamp: f.destinationStamp, mirrorsVolumeRoot: f.mirrorsVolumeRoot)
            }
            marker.folders = byID.values.sorted { $0.destinationName < $1.destinationName }
            do { try DestinationValidator.writeMarker(marker, ctx: ctx); return nil } catch { return "\(error)" }
        }
        switch result {
        case nil: deviceNotResponding("marker")
        case let error??: store.tech(.error, "device", "marker write failed: \(error)")
        case .some(nil): break
        }
    }

    private func saveConfig() throws {
        do { try configStore.save(config) } catch {
            store.tech(.error, "config", "save failed: \(error)")
            store.record(ActivityEntry(kind: .failed, result: .failed, message: "Não foi possível salvar a configuração do Mirror no Mac. A alteração vale até o app ser fechado."))
            throw error
        }
    }

    // MARK: - Device

    private func validateDevice(reason: String) {
        dispatchPrecondition(condition: .onQueue(control))
        // A job is stuck in a system call and could not be given up (one is already abandoned): the device is
        // not usable, whatever a fresh check says, until one of them returns.
        if waitingForStuckWorker { deviceNotResponding("worker still stuck (\(reason))"); return }
        guard let dest = config.destination else {
            refreshVolumeList()
            device = .notConfigured
            publishSoon()
            return
        }
        let listVolumes = env.volumes, folders = config.folders
        // All device reads happen on the gate's queue; the control queue waits a bounded time.
        guard let facts = gate.run({ Self.collectFacts(dest: dest, volumes: listVolumes, folders: folders) }) else {
            deviceNotResponding("validate (\(reason))")
            return
        }
        volumes = facts.volumes
        let previous = device
        switch facts.validation {
        case .ready(let ctx, let vol):
            currentVolume = vol
            if let live = facts.live { liveVolume = live; liveVolume?.name = vol.name }
            if case .ready(let old) = previous, old == ctx { break }
            device = .ready(ctx)
            // Leftover temporary files are removed by the worker at the start of the next full pass (one
            // writer at a time on the destination), never from here.
            applyRegistration(facts, ctx: ctx)
            for id in runtime.keys { runtime[id]?.needsFull = true; runtime[id]?.verified = false }
            spaceExhaustedAt = nil
            store.tech(.info, "device", "ready (\(reason)): \(vol.path) dev=\(ctx.deviceID) fs=\(vol.fileSystemType)")
            switch previous {
            case .disconnected, .problem(.markerMissing), .problem(.foreignMirror), .problem(.readOnly), .problem(.identityUncertain):
                store.record(ActivityEntry(kind: .deviceConnected, result: .info, message: "\(vol.name) conectado."))
                if !config.folders.isEmpty, reason != "launch" {
                    store.record(ActivityEntry(kind: .syncResumed, result: .info, message: "Sincronização retomada."))
                }
            case .problem(.notResponding):
                store.record(ActivityEntry(kind: .syncResumed, result: .info, message: "\(vol.name) voltou a responder. Sincronização retomada."))
            default: break
            }
        case .notConnected:
            if case .ready = previous {
                store.record(ActivityEntry(kind: .deviceDisconnected, result: .info, message: "\(dest.volumeName) desconectado."))
            }
            job?.cancel.cancel(.deviceRemoving)
            device = .disconnected
            currentVolume = nil
            liveVolume = nil
        case .problem(let p, let vol):
            job?.cancel.cancel(.deviceRemoving)
            currentVolume = vol
            if previous != .problem(p) {
                store.tech(.error, "device", "problem \(p) on \(vol.path) (uuid=\(vol.uuid ?? "-"))")
                store.record(ActivityEntry(kind: .failed, result: .failed, message: p.message))
                notify(id: "device-\(p)", title: "Atenção ao dispositivo", body: p.message)
            }
            device = .problem(p)
        }
        publishSoon()
        kick()
    }

    private func handle(_ event: SystemEvent) {
        switch event {
        case .volumeMounted(let path):
            store.tech(.info, "device", "mounted \(path)")
            validateDevice(reason: "mount")
        case .volumeWillUnmount(let path):
            if !env.approveUnmounts { releaseForEject(path: path, via: "finder") }
        case .volumeUnmounted(let path):
            store.tech(.info, "device", "unmounted \(path)")
            if case .ready(let ctx) = device, ctx.volumePath == path { validateDevice(reason: "unmount") }
            else { refreshVolumeList(); publishSoon() }
        case .willSleep:
            store.tech(.info, "power", "will sleep")
            sleeping = true
            sleepingSince = Date()
            job?.cancel.cancel(.sleeping)
        case .didWake:
            store.tech(.info, "power", "did wake")
            control.asyncAfter(deadline: .now() + 5) { [weak self] in
                guard let self else { return }
                self.sleeping = false
                self.sleepingSince = nil
                for id in self.runtime.keys { self.runtime[id]?.needsFull = true }
                self.validateDevice(reason: "wake")
            }
        }
    }

    /// Decide on the control queue so approval and scheduling cannot race each other.
    func unmountRequested(_ path: String) -> String? {
        guard readyVolumePath.withLock({ $0 }) == path else { return nil }
        let result = OSAllocatedUnfairLock<(finished: Bool, reason: String?)>(initialState: (false, nil))
        let done = DispatchSemaphore(value: 0)
        let busy = "O Mirror ainda está encerrando a transferência. Aguarde e tente ejetar novamente."
        control.async { [self] in
            result.withLock { decision in
                guard !decision.finished else { return }
                if case .ready(let ctx) = device, ctx.volumePath == path {
                    if !preferences.paused {
                        decision.reason = "Pause a sincronização no Mirror antes de ejetar o dispositivo. Depois, tente ejetar novamente."
                    } else if job != nil || !abandonedJobs.isEmpty {
                        decision.reason = busy
                    } else {
                        releaseForEject(path: path, via: "disk arbitration")
                    }
                }
                decision.finished = true
            }
            done.signal()
        }
        _ = done.wait(timeout: .now() + 2)
        let reason = result.withLock { decision in
            if !decision.finished { decision = (true, busy) }
            return decision.reason
        }
        if let reason { onEjectDenied?(reason) }
        return reason
    }

    /// The user asked to eject the destination: nothing new is scheduled on it; the job is cancelled.
    private func releaseForEject(path: String, via: String) {
        dispatchPrecondition(condition: .onQueue(control))
        guard case .ready(let ctx) = device, ctx.volumePath == path else { return }
        store.tech(.info, "device", "eject requested (\(via)) for \(path): releasing")
        job?.cancel.cancel(.deviceRemoving)
        device = .disconnected
        ejected = true
        let name = currentVolume?.name ?? config.destination?.volumeName ?? "Dispositivo"
        store.record(ActivityEntry(kind: .deviceDisconnected, result: .info, message: "\(name) ejetado. Reconecte o dispositivo para voltar a usá-lo no Mirror."))
        // If the eject does not happen (volume kept busy by another app), pick the device up again.
        control.asyncAfter(deadline: .now() + 15) { [weak self] in self?.validateDevice(reason: "eject check") }
        publishSoon()
    }

    // MARK: - File events

    private func restartWatcher() {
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

    private func handle(_ events: [FSEventsWatcher.Event]) {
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
                store.tech(.info, "churn", "\(f.displayName): continuous changes; syncs wait for calm or \(Int(env.churnLimits.checkInterval))s")
                store.record(ActivityEntry(kind: .info, result: .info, folderID: f.id, folderName: f.displayName,
                                           message: "\(f.displayName) está sendo alterada continuamente. A cópia será feita quando as alterações pararem ou, no máximo, a cada hora."))
            }
            churn[id] = monitor
        }
        updateActivityAssertion()
        // The audit gives way at the end of the file it is verifying (it resumes afterwards from there).
        if let j = job, j.isAudit { j.yield.cancel(.superseded) }
        publishSoon()
        kick()
    }

    static func clock(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "pt_BR")
        f.dateFormat = "HH:mm"
        return f.string(from: date)
    }

    static func isInsideExcluded(_ rel: String, _ matcher: ExclusionMatcher) -> Bool { matcher.isInsideExcluded(rel) }

    // MARK: - Scheduling

    private var canRun: Bool {
        guard !preferences.paused, !sleeping, !shuttingDown, spaceExhaustedAt == nil, case .ready = device else { return false }
        return true
    }

    private func kick() {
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

    /// Ends the continuous-change state of folders whose changes have stopped (their queued work then runs).
    private func refreshChurn(now: Date) {
        for (id, var monitor) in churn {
            guard let f = config.folders.first(where: { $0.id == id }) else { churn[id] = nil; continue }
            if monitor.refresh(now: now) == .ended {
                store.tech(.info, "churn", "\(f.displayName): changes stopped")
                store.record(ActivityEntry(kind: .info, result: .info, folderID: f.id, folderName: f.displayName,
                                           message: "As alterações em \(f.displayName) pararam. A pasta será sincronizada agora."))
            }
            churn[id] = monitor
        }
    }

    /// When a folder changing continuously may be synced again; nil when it is not held back. A folder still
    /// making its first copy, or one the user asked to sync now, is never held back.
    private func heldBack(_ f: FolderMapping, now: Date) -> Date? {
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
        churn[f.id]?.checked(at: Date())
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

    /// Persisted progress of each running audit at its start (the totals of earlier, interrupted runs).
    private var auditBase: [Int: AuditProgress] = [:]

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

    // MARK: - Health

    private func startHealthTimer() {
        let t = DispatchSource.makeTimerSource(queue: control)
        t.schedule(deadline: .now() + env.healthInterval, repeating: env.healthInterval, leeway: .seconds(5))
        t.setEventHandler { [weak self] in self?.healthTick() }
        t.resume()
        healthTimer = t
    }

    /// Free space and other live values of the destination volume, read through the gate.
    @discardableResult
    private func refreshLiveVolume() -> VolumeInfo? {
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

    private func notify(id: String, title: String, body: String, force: Bool = false) {
        guard preferences.notificationsEnabled, let notifier else { return }
        if !force, let last = lastNotified[id], Date().timeIntervalSince(last) < 3600 { return }
        lastNotified[id] = Date()
        notifier.notify(id: id, title: title, body: body)
    }

    private func notifyAttentionIfNeeded() {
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

    private func publishSoon() {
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

    private func buildSnapshot() -> StatusSnapshot {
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
                detail = "Muitas alterações seguidas. A cópia será feita quando elas pararem ou, no máximo, às \(Self.clock(until))."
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
            overall = .changing; message = "Uma pasta está em alteração contínua. A cópia será feita quando as alterações pararem ou, no máximo, a cada hora."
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

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

// MARK: - Destinations (1.0.5)

extension MirrorService {
    static func allocatedKey(_ id: UUID) -> String { "storage.allocated.\(id.uuidString)" }
    static func estimateKey(_ id: UUID) -> String { "storage.estimate.\(id.uuidString)" }
    /// Bytes written by jobs of a copy not yet completed once (first copy, or after a destination change).
    static func copiedKey(_ id: UUID) -> String { "storage.copied.\(id.uuidString)" }
    private static let estimatorQueue = DispatchQueue(label: "mirror.estimator", qos: .utility)

    /// Another association's place on the device.
    struct Occupant: Sendable { var name: String; var rel: String }

    /// Everything planning needs, captured on the control queue and used on the gate's queue.
    struct PlanInput: Sendable {
        var ctx: DestinationContext
        var rootName: String
        var defaultBase: String
        var others: [Occupant]
        var configIDs: Set<UUID>
        /// When changing a destination: the folder's current place, which the new one may not overlap.
        var current: String?
    }

    struct PlanResult: Sendable {
        var plan: DestinationPlan
        /// Marker entry of the previous copy (adding only).
        var reuseID: UUID?
        /// Identity of the existing directory, recorded when the user accepts to use it.
        var stamp: String?
    }

    private func planInput(_ ctx: DestinationContext, excluding: UUID? = nil) -> PlanInput? {
        guard let d = config.destination else { return nil }
        let others = config.folders.filter { $0.id != excluding && !$0.isAwaitingAuthorization }
            .map { Occupant(name: $0.displayName, rel: $0.relativeDestination(rootName: d.rootName)) }
        let current = excluding.flatMap { id in config.folders.first { $0.id == id && !$0.isAwaitingAuthorization && $0.mirrorsVolumeRoot != true } }
            .map { $0.relativeDestination(rootName: d.rootName) }
        return PlanInput(ctx: ctx, rootName: d.rootName, defaultBase: d.defaultBase, others: others,
                         configIDs: Set(config.folders.map(\.id)), current: current)
    }

    static func displayPath(_ ctx: DestinationContext, _ rel: String) -> String { rel.isEmpty ? ctx.volumePath : ctx.volumePath + "/" + rel }

    /// Folder name for a source on a device of type `fsType`: characters the format refuses become "-".
    static func folderName(for path: String, fsType: String) -> String {
        var name = (path as NSString).lastPathComponent
        if fsType == "exfat" || fsType == "msdos" {
            let forbidden = CharacterSet(charactersIn: "\"*:<>?\\|").union(.controlCharacters)
            name = String(String.UnicodeScalarView(name.unicodeScalars.map { forbidden.contains($0) ? "-" : $0 }))
            while name.hasSuffix(" ") || name.hasSuffix(".") { name.removeLast() }
        }
        if name.isEmpty || name.hasPrefix(".") { name = "Pasta" + name }
        return name
    }

    enum Probe: Sendable { case missing, directory(items: Int, stamp: String?), unusable(String) }

    /// Device reads only (gate's queue). Links in the path are refused, never followed.
    static func probe(_ ctx: DestinationContext, _ rel: String) -> Probe {
        do {
            switch try ManagedFolder.locate(ctx, path: ctx.volumeRealPath + "/" + rel) {
            case .missing: return .missing
            case .ready(let p):
                guard let names = try? FileManager.default.contentsOfDirectory(atPath: p) else {
                    return .unusable("Não foi possível ler a pasta escolhida no dispositivo.")
                }
                return .directory(items: names.filter { $0 != ".DS_Store" }.count, stamp: DestinationGuard.stamp(p))
            case .parentMissing: return .unusable("A pasta escolhida não existe mais no dispositivo.")
            case .notDirectory: return .unusable("Já existe no dispositivo um arquivo com esse nome.")
            }
        } catch {
            return .unusable("Essa pasta não pode ser usada: ela passa por um atalho (link) ou não está acessível.")
        }
    }

    /// Rules that do not need the device: reserved places, other associations, the folder's current copy.
    static func ruleProblem(_ rel: String, _ input: PlanInput) -> String? {
        if let p = DestinationLayout.reservedProblem(rel, rootName: input.rootName, fsType: input.ctx.caps.type) { return p }
        if let cur = input.current, DestinationLayout.overlaps(rel, cur) {
            return DestinationLayout.key(rel) == DestinationLayout.key(cur)
                ? "A cópia já está nessa pasta."
                : "O novo destino não pode ficar dentro da cópia atual nem contê-la: a cópia atual é preservada como está."
        }
        return DestinationLayout.conflict(rel, with: input.others.map { ($0.name, $0.rel) })
    }

    /// Where `canonical` would be mirrored for `choice` (gate's queue). Never writes.
    static func planOne(_ canonical: String, _ choice: DestinationChoice, _ input: PlanInput, marker: VolumeMarker?) -> PlanResult {
        let ctx = input.ctx
        func result(_ rel: String, _ state: DestinationPlan.State, suggestion: DestinationChoice? = nil,
                    reuse: UUID? = nil, stamp: String? = nil) -> PlanResult {
            PlanResult(plan: DestinationPlan(sourcePath: canonical, relativePath: rel, displayPath: displayPath(ctx, rel),
                                             state: state, suggestion: suggestion), reuseID: reuse, stamp: stamp)
        }
        if choice.contentsAtVolumeRoot {
            guard input.others.isEmpty else {
                return result("", .invalid("O espelhamento diretamente na raiz aceita uma origem por dispositivo. Use uma pasta exclusiva para manter várias associações."))
            }
            let previous = marker?.folders.first { $0.sourcePath == canonical && $0.mirrorsVolumeRoot == true && !input.configIDs.contains($0.id) }
            var root = result("", .willCreate, reuse: previous?.id)
            root.plan.contentsAtVolumeRoot = true
            return root
        }
        guard let base = DestinationLayout.normalize(choice.base ?? input.defaultBase) else {
            return result(choice.base ?? "", .invalid("Pasta de destino inválida."))
        }
        if !base.isEmpty {
            switch probe(ctx, base) {
            case .missing:
                if !(choice.direct && choice.createFolder) { return result(base, .invalid("A pasta escolhida não existe mais no dispositivo.")) }
            case .unusable(let m): return result(base, .invalid(m))
            case .directory: break
            }
        }
        let k = DestinationLayout.key
        // A folder inside a mirrored copy is never a base: everything in a copy belongs to its source.
        if !choice.direct {
            for o in input.others where k(base) == k(o.rel) || k(base).hasPrefix(k(o.rel) + "/") {
                return result(base, .invalid("Essa pasta fica dentro da pasta espelhada de \(o.name)."))
            }
            if let cur = input.current, k(base) == k(cur) || k(base).hasPrefix(k(cur) + "/") {
                return result(base, .invalid("O novo destino não pode ficar dentro da cópia atual: ela é preservada como está."))
            }
        }
        // A copy of this same source made by Mirror on this device, not in use: offered for reuse.
        let previous = marker?.folders.first { $0.sourcePath == canonical && !input.configIDs.contains($0.id) }

        if choice.direct {
            if let p = ruleProblem(base, input) { return result(base, .invalid(p)) }
            if choice.createFolder, case .missing = probe(ctx, base) {
                let parent = (base as NSString).deletingLastPathComponent
                if parent.isEmpty || { if case .directory = probe(ctx, parent) { return true }; return false }() {
                    return result(base, .willCreate)
                }
                return result(base, .invalid("A pasta que receberia a nova pasta não existe no dispositivo."))
            }
            guard case .directory(let n, let stamp) = probe(ctx, base) else {
                return result(base, .invalid("A pasta escolhida não existe mais no dispositivo."))
            }
            if n == 0 { return result(base, .empty, stamp: stamp) }
            let sub = DestinationChoice(base: base, direct: false)
            if let e = previous, k(e.relativeDestination(rootName: input.rootName)) == k(base) {
                return result(base, .previousCopy(items: n), suggestion: sub, reuse: e.id, stamp: e.destinationStamp ?? stamp)
            }
            return result(base, .occupied(items: n), suggestion: sub, stamp: stamp)
        }

        if let e = previous {
            let rel = e.relativeDestination(rootName: input.rootName)
            if k((rel as NSString).deletingLastPathComponent) == k(base), ruleProblem(rel, input) == nil,
               case .directory(let n, let stamp) = probe(ctx, rel), n > 0 {
                return result(rel, .previousCopy(items: n), reuse: e.id, stamp: e.destinationStamp ?? stamp)
            }
        }
        let name = folderName(for: canonical, fsType: ctx.caps.type)
        var taken: [String] = []
        for _ in 0..<100 {
            let candidate = SourceValidator.uniqueDestinationName(for: name, taken: taken)
            let rel = DestinationLayout.join(base, candidate)
            if let p = DestinationLayout.reservedProblem(rel, rootName: input.rootName, fsType: ctx.caps.type) { return result(rel, .invalid(p)) }
            if ruleProblem(rel, input) != nil { taken.append(candidate); continue }
            switch probe(ctx, rel) {
            case .missing: return result(rel, .willCreate)
            case .directory(0, let stamp): return result(rel, .empty, stamp: stamp)
            // Existing files (not ours) are never mixed with the copy: the next free name is used.
            case .directory, .unusable: taken.append(candidate)
            }
        }
        return result(base, .invalid("Não foi possível encontrar um nome livre nessa pasta."))
    }

    /// Stores a relative destination in a mapping. One level inside the Mirror folder is stored as in 1.0.4.
    static func assign(_ rel: String, to m: inout FolderMapping, rootName: String) {
        let parts = rel.split(separator: "/").map(String.init)
        m.destinationName = parts.last ?? rel
        m.destinationPath = parts.count == 2 && parts[0] == rootName ? nil : rel
    }

    // MARK: Commands

    /// Shows where each source would be mirrored, before anything is added.
    public func planDestinations(_ paths: [String], choice: DestinationChoice, completion: @escaping @Sendable ([DestinationPlan]) -> Void) {
        control.async { [self] in
            @Sendable func invalid(_ p: String, _ m: String) -> DestinationPlan {
                DestinationPlan(sourcePath: p, relativePath: "", displayPath: "", state: .invalid(m))
            }
            guard case .ready(let ctx) = device, let input = planInput(ctx) else {
                completion(paths.map { invalid($0, "Conecte o dispositivo de destino para escolher onde as cópias ficam.") })
                return
            }
            if (choice.direct || choice.contentsAtVolumeRoot) && paths.count > 1 {
                completion(paths.map { invalid($0, "Para espelhar diretamente em uma pasta, adicione uma pasta de origem por vez.") })
                return
            }
            let sources: [(raw: String, canonical: String?, problem: String?)] = paths.map { p in
                let v = validateSource(p)
                return (p, v.accepted?.canonicalPath, v.problem)
            }
            let rootName = input.rootName
            let planned: [DestinationPlan]? = gate.run {
                let marker = DestinationValidator.readMarker(volumePath: ctx.volumePath, rootName: rootName)
                var input = input
                var out: [DestinationPlan] = []
                for s in sources {
                    guard let canonical = s.canonical else { out.append(invalid(s.raw, s.problem ?? "")); continue }
                    let r = Self.planOne(canonical, choice, input, marker: marker)
                    out.append(r.plan)
                    // Sources added together never share a destination.
                    if r.plan.problem == nil { input.others.append(Occupant(name: (canonical as NSString).lastPathComponent, rel: r.plan.relativePath)) }
                }
                return out
            }
            guard let planned else {
                deviceNotResponding("plan destinations")
                completion(paths.map { invalid($0, "O dispositivo não está respondendo. Tente novamente em alguns instantes.") })
                return
            }
            completion(planned)
        }
    }

    /// Adds folders to the destinations chosen by the user (always re-planned here: the device may have changed).
    public func addFolders(_ requests: [FolderRequest], completion: @escaping @Sendable ([AddFolderResult]) -> Void) {
        control.async { [self] in
            let results = addRequests(requests)
            afterFolderChange()
            completion(results)
        }
    }

    private func addRequests(_ requests: [FolderRequest]) -> [AddFolderResult] {
        guard case .ready(let ctx) = device, let rootName = config.destination?.rootName else {
            return requests.map { .rejected(path: $0.path, reason: "Conecte o dispositivo de destino para escolher onde a cópia fica.") }
        }
        var results: [AddFolderResult] = []
        for r in requests {
            let checked = validateSource(r.path)
            guard let accepted = checked.accepted else { results.append(.rejected(path: r.path, reason: checked.problem ?? "")); continue }
            if (r.choice.direct || r.choice.contentsAtVolumeRoot) && requests.count > 1 {
                results.append(.rejected(path: r.path, reason: "Para espelhar diretamente em uma pasta, adicione uma pasta de origem por vez."))
                continue
            }
            guard let input = planInput(ctx) else { break }
            let canonical = accepted.canonicalPath, choice = r.choice
            guard let planned = gate.run({
                Self.planOne(canonical, choice, input, marker: DestinationValidator.readMarker(volumePath: ctx.volumePath, rootName: rootName))
            }) else {
                deviceNotResponding("add folder")
                results.append(.rejected(path: r.path, reason: "O dispositivo não está respondendo. Tente novamente em alguns instantes."))
                continue
            }
            let plan = planned.plan
            if let p = plan.problem { results.append(.rejected(path: r.path, reason: p)); continue }
            if plan.needsConsent && !r.acceptExisting { results.append(.needsDestinationConsent(plan)); continue }
            var underReview = false
            if case .occupied = plan.state { underReview = true }

            var mapping = FolderMapping(id: planned.reuseID ?? UUID(), sourcePath: canonical, sourceInode: accepted.inode, destinationName: "")
            mapping.mirrorsVolumeRoot = choice.contentsAtVolumeRoot ? true : nil
            Self.assign(plan.relativePath, to: &mapping, rootName: rootName)
            // Using an existing folder: its identity now, so that a later replacement is noticed.
            mapping.destinationStamp = plan.needsConsent ? planned.stamp : nil
            config.folders.append(mapping)
            runtime[mapping.id] = FolderRuntime()
            if underReview { config.foldersUnderReview = (config.foldersUnderReview ?? []) + [mapping.id] }
            do { try saveConfig() } catch {
                config.folders.removeAll { $0.id == mapping.id }
                config.foldersUnderReview?.removeAll { $0 == mapping.id }
                runtime[mapping.id] = nil
                results.append(.rejected(path: r.path, reason: "Não foi possível salvar a configuração."))
                continue
            }
            updateMarker(ctx)
            estimateInBackground(mapping)
            store.tech(.info, "config", "added \(canonical) -> \(plan.relativePath) state=\(plan.state) review=\(underReview)")
            let message: String
            switch plan.state {
            case .previousCopy: message = "\(mapping.displayName) foi adicionada, reutilizando a cópia existente em \(plan.displayPath)."
            case .occupied: message = "\(mapping.displayName) foi adicionada usando \(plan.displayPath), que já tinha arquivos. Nenhum deles será apagado sem sua confirmação."
            default: message = "\(mapping.displayName) foi adicionada. A cópia fica em \(plan.displayPath)."
            }
            store.record(ActivityEntry(kind: .info, result: .info, folderID: mapping.id, folderName: mapping.displayName,
                                       sourcePath: mapping.sourcePath, destinationPath: plan.displayPath, message: message))
            results.append(.added(name: mapping.destinationName))
        }
        return results
    }

    /// What moving a folder's copy to `choice` would do. Nothing is changed.
    public func planDestinationChange(_ id: UUID, choice: DestinationChoice, completion: @escaping @Sendable (DestinationChangePlan?) -> Void) {
        control.async { [self] in
            guard case .ready(let ctx) = device, let f = config.folders.first(where: { $0.id == id }),
                  let input = planInput(ctx, excluding: id) else { completion(nil); return }
            let sourceBytes = store.stats(folderID: id).totalBytes
            let free = (liveVolume ?? currentVolume)?.availableCapacity
            let oldDisplay = f.mirrorsVolumeRoot == true ? ctx.volumeRealPath : input.current.map { Self.displayPath(ctx, $0) } ?? ""
            let result: DestinationChangePlan? = gate.run {
                let r = Self.planOne(f.sourcePath, choice, input, marker: nil)
                var reusable = false
                if !choice.contentsAtVolumeRoot, f.mirrorsVolumeRoot != true, let cur = input.current, ctx.caps.type == "apfs", case .willCreate = r.plan.state,
                   case .directory(let n, _) = Self.probe(ctx, cur) { reusable = n > 0 }
                return DestinationChangePlan(plan: r.plan, oldDisplayPath: oldDisplay, canReuseCopy: reusable, sourceBytes: sourceBytes, freeBytes: free)
            }
            if result == nil { deviceNotResponding("plan change") }
            completion(result)
        }
    }

    /// Moves a folder's mirror to a new place. The current copy is never moved, changed or deleted: the folder
    /// simply stops being managed there. Returns nil, or why nothing was changed.
    public func changeDestination(_ id: UUID, choice: DestinationChoice, acceptExisting: Bool, reuseCopy: Bool,
                                  completion: @escaping @Sendable (String?) -> Void) {
        control.async { [self] in
            guard case .ready(let ctx) = device, let rootName = config.destination?.rootName,
                  let i = config.folders.firstIndex(where: { $0.id == id }), let input = planInput(ctx, excluding: id) else {
                completion("Conecte o dispositivo de destino para mudar onde a cópia fica.")
                return
            }
            let f = config.folders[i]
            guard let planned = gate.run({ Self.planOne(f.sourcePath, choice, input, marker: nil) }) else {
                deviceNotResponding("change destination")
                completion("O dispositivo não está respondendo. Tente novamente em alguns instantes.")
                return
            }
            let plan = planned.plan
            if let p = plan.problem { completion(p); return }
            if plan.needsConsent && !acceptExisting { completion("A pasta escolhida já tem arquivos. Confirme antes de usá-la."); return }
            // The old association stops now; nothing is written anywhere until the new place is in effect.
            if job?.folderID == id { job?.cancel.cancel(.configurationChanged) }
            let authorizing = f.isAwaitingAuthorization
            let oldDisplay = f.mirrorsVolumeRoot == true ? ctx.volumeRealPath : input.current.map { Self.displayPath(ctx, $0) } ?? ""
            let oldAbsolute = ctx.destination(of: f)
            var m = f
            m.mirrorsVolumeRoot = choice.contentsAtVolumeRoot ? true : nil
            Self.assign(plan.relativePath, to: &m, rootName: rootName)
            m.destinationStamp = plan.needsConsent ? planned.stamp : nil
            m.awaitingAuthorization = nil
            config.folders[i] = m
            let wasUnderReview = config.foldersUnderReview?.contains(id) == true
            if case .occupied = plan.state, !wasUnderReview { config.foldersUnderReview = (config.foldersUnderReview ?? []) + [id] }
            do { try saveConfig() } catch {
                config.folders[i] = f
                if !wasUnderReview { config.foldersUnderReview?.removeAll { $0 == id } }
                completion("Não foi possível salvar a configuração.")
                return
            }
            var rt = runtime[id] ?? FolderRuntime()
            rt.needsFull = true; rt.verified = false; rt.held = nil; rt.approvedDeletions = 0
            rt.dirty = []; rt.firstDirtyAt = nil; rt.destinationReplaced = false
            if case .willCreate = plan.state, reuseCopy, !authorizing, f.mirrorsVolumeRoot != true, !choice.contentsAtVolumeRoot { rt.cloneFrom = oldAbsolute } else { rt.cloneFrom = nil }
            runtime[id] = rt
            var stats = store.stats(folderID: id); stats.initialDone = false; store.saveStats(folderID: id, stats)
            store.removeIssues(folderID: id)
            store.setMeta(Self.auditKey(id), nil)
            store.setMeta(Self.auditDoneKey(id), nil)
            store.setMeta(Self.allocatedKey(id), nil)
            store.setMeta(Self.copiedKey(id), nil)
            updateMarker(ctx)
            store.tech(.info, "config", "destination of \(f.displayName): \(input.current ?? "-") -> \(plan.relativePath) reuse=\(reuseCopy)")
            store.record(ActivityEntry(kind: .info, result: .info, folderID: id, folderName: f.displayName, sourcePath: f.sourcePath,
                                       destinationPath: plan.displayPath,
                                       message: authorizing
                                        ? "\(f.displayName) foi autorizada neste dispositivo. A cópia fica em \(plan.displayPath)."
                                        : "O destino de \(f.displayName) mudou para \(plan.displayPath). A cópia anterior foi mantida em \(oldDisplay)."))
            afterFolderChange()
            completion(nil)
        }
    }

    /// The user accepts that the folder's destination directory (replaced outside the app) is the one to use.
    /// Every deletion in it is then held for confirmation.
    public func useDestinationAnyway(_ id: UUID) {
        control.async { [self] in
            guard case .ready(let ctx) = device, let i = config.folders.firstIndex(where: { $0.id == id }),
                  runtime[id]?.destinationReplaced == true else { return }
            let f = config.folders[i]
            let found: String?? = gate.run {
                guard case .ready(let p)? = try? ManagedFolder.locate(ctx, f) else { return nil }
                return DestinationGuard.stamp(p)
            }
            guard let stamp = found ?? nil else { return }
            config.folders[i].destinationStamp = stamp
            if config.foldersUnderReview?.contains(id) != true { config.foldersUnderReview = (config.foldersUnderReview ?? []) + [id] }
            try? saveConfig()
            runtime[id]?.destinationReplaced = false
            runtime[id]?.needsFull = true
            updateMarker(ctx)
            store.record(ActivityEntry(kind: .info, result: .info, folderID: id, folderName: f.displayName,
                                       message: "\(f.displayName) passa a usar a pasta de destino atual. Nenhum arquivo dela será apagado sem sua confirmação."))
            publishSoon(); kick()
        }
    }

    /// Default place for new copies on this device: a folder relative to its root ("" = root; nil = the Mirror folder).
    public func setDefaultFolder(_ rel: String?, completion: @escaping @Sendable (String?) -> Void) {
        control.async { [self] in
            guard var dest = config.destination else { completion("Escolha primeiro um dispositivo de destino."); return }
            var value: String? = nil
            if let rel {
                guard let n = DestinationLayout.normalize(rel) else { completion("Pasta inválida."); return }
                if n != dest.rootName {
                    guard case .ready(let ctx) = device else { completion("Conecte o dispositivo para escolher a pasta."); return }
                    if !n.isEmpty {
                        if n.split(separator: "/").contains(where: { $0.hasPrefix(".") }) { completion("Pastas ocultas não podem ser usadas."); return }
                        for f in config.folders {
                            let o = f.relativeDestination(rootName: dest.rootName)
                            let k = DestinationLayout.key
                            if k(n) == k(o) || k(n).hasPrefix(k(o) + "/") { completion("Essa pasta já é a cópia espelhada de \(f.displayName)."); return }
                        }
                        guard let probe = gate.run({ Self.probe(ctx, n) }) else { deviceNotResponding("default folder"); completion("O dispositivo não está respondendo."); return }
                        guard case .directory = probe else { completion("A pasta escolhida não existe no dispositivo."); return }
                    }
                    value = n
                }
            }
            dest.defaultFolder = value
            config.destination = dest
            do { try saveConfig() } catch { completion("Não foi possível salvar a configuração."); return }
            store.tech(.info, "config", "default folder: \(value.map { "\"\($0)\"" } ?? "Mirror")")
            publishSoon()
            completion(nil)
        }
    }

    /// Size of sources on the Mac (read-only walk, bounded in time, off the control queue).
    public func estimateSources(_ paths: [String], completion: @escaping @Sendable (SourceEstimate) -> Void) {
        Self.estimatorQueue.async { completion(Self.estimate(paths, budget: 20)) }
    }

    static func estimate(_ paths: [String], budget: TimeInterval) -> SourceEstimate {
        let deadline = Date().addingTimeInterval(budget)
        var files = 0, bytes: Int64 = 0, complete = true
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey]
        outer: for p in paths {
            guard let e = FileManager.default.enumerator(at: URL(fileURLWithPath: p), includingPropertiesForKeys: keys,
                                                         options: [], errorHandler: { _, _ in true }) else { continue }
            for case let url as URL in e {
                guard let v = try? url.resourceValues(forKeys: Set(keys)), v.isRegularFile == true else { continue }
                files += 1
                bytes += Int64(v.fileSize ?? 0)
                if files % 2000 == 0, Date() > deadline { complete = false; break outer }
            }
        }
        return SourceEstimate(files: files, bytes: bytes, complete: complete)
    }

    private func estimateInBackground(_ f: FolderMapping) {
        let store = self.store, id = f.id
        estimateSources([f.sourcePath]) { [weak self] e in
            store.setMeta(Self.estimateKey(id), String(e.bytes))
            guard let self else { return }
            self.control.async { self.publishSoon() }
        }
    }

    /// Records what a job found about the folder's destination directory.
    private func recordDestinationState(_ f: FolderMapping, outcome: JobOutcome, rt: inout FolderRuntime) {
        rt.destinationReplaced = outcome.destinationReplaced
        guard let stamp = outcome.destinationStamp, let i = config.folders.firstIndex(where: { $0.id == f.id }),
              config.folders[i].destinationPath == f.destinationPath, config.folders[i].destinationName == f.destinationName,
              config.folders[i].destinationStamp != stamp else { return }
        config.folders[i].destinationStamp = stamp
        try? saveConfig()
        if case .ready(let ctx) = device { updateMarker(ctx) }
    }

    /// Space on the device, from the volume's figures and the last complete passes (no scan).
    private func storageSummary(_ vol: VolumeInfo, folders: [FolderSnapshot]) -> StorageSummary {
        var managed: Int64 = 0, sources: Int64 = 0, pending: Int64 = 0
        var firstCopies: [UUID: StorageSummary.FirstCopyProgress] = [:]
        for f in folders {
            let estimate = store.meta(Self.estimateKey(f.id)).flatMap(Int64.init)
            let size = f.totalBytes > 0 ? f.totalBytes : (estimate ?? 0)
            sources += size
            if let d = f.destinationEstimate { managed += d }
            else if f.status != .awaitingAuthorization { pending += size }
        }
        // First copies: what the jobs already wrote (persisted per job, plus the running job's live count).
        for f in folders where f.destinationEstimate == nil && f.status != .awaitingAuthorization {
            var copied = store.meta(Self.copiedKey(f.id)).flatMap(Int64.init) ?? 0
            if let j = job, j.folderID == f.id, !j.isAudit {
                let p = progress.snapshot
                copied += p.bytesDone + p.currentItemCopied
            }
            let size = f.totalBytes > 0 ? f.totalBytes : (store.meta(Self.estimateKey(f.id)).flatMap(Int64.init) ?? 0)
            managed += copied
            pending -= min(copied, size)
            firstCopies[f.id] = StorageSummary.FirstCopyProgress(copied: min(copied, size), total: size)
        }
        // The volume's figures are refreshed by the health check (every 30 s), while the copies' share moves
        // with each file: Mirror's share is never cut down to a stale "used"; the rest of "used" is other files.
        let used = max(0, vol.totalCapacity - vol.availableCapacity)
        managed = min(managed, vol.totalCapacity)
        pending = max(0, pending)
        var summary = StorageSummary(capacity: vol.totalCapacity, free: vol.availableCapacity, managedEstimate: managed,
                                     otherEstimate: max(0, used - managed), sourcesBytes: sources, pendingEstimate: pending)
        summary.firstCopies = firstCopies
        return summary
    }
}
