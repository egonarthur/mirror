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

    struct FolderRuntime {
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

    enum JobKind { case sync(scopes: [SyncScope], full: Bool), audit }

    struct RunningJob {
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
    let env: Environment
    let configStore: ConfigStore
    let control = DispatchQueue(label: "mirror.control", qos: .utility)
    var worker = DispatchQueue(label: "mirror.worker", qos: .utility)
    let progress = JobProgress()
    /// Folders changed continuously on a large scale (control queue only).
    var churn: [UUID: ChurnMonitor] = [:]
    /// Folders the user asked to sync now: not held back once, even while changing continuously.
    var manualSync = Set<UUID>()

    // State (control queue only).
    var config = AppConfig()
    var runtime: [UUID: FolderRuntime] = [:]
    var device: DeviceState = .notConfigured {
        didSet {
            if case .ready(let c) = device { readyVolumePath.withLock { $0 = c.volumePath } } else { readyVolumePath.withLock { $0 = nil } }
            if case .disconnected = device {} else { ejected = false }
        }
    }
    /// Mount path of the destination while it is ready, readable without the control queue (unmount approval).
    let readyVolumePath = OSAllocatedUnfairLock<String?>(initialState: nil)
    /// The device left because the user ejected it (not unplugged, not failed). Only meaningful while disconnected.
    var ejected = false
    private var unmountApproval: UnmountApproval?
    public var onEjectDenied: (@Sendable (String) -> Void)?
    var currentVolume: VolumeInfo?
    var volumes: [VolumeInfo] = []
    var job: RunningJob? { didSet { updateActivityAssertion() } }
    /// Cancellation token of the running job, readable without the control queue (used by `stop()`).
    private let runningCancel = OSAllocatedUnfairLock<CancellationToken?>(initialState: nil)
    /// Declared to the system while work runs or is pending (see `needsActivity`), so that App Nap does not delay
    /// copies or their timers when no window is visible.
    private var activity: NSObjectProtocol?
    var generation = 0
    /// Jobs given up by the health monitor that have not returned yet (at most one: see `abandonWorker`).
    var abandonedJobs = Set<Int>()
    var waitingForStuckWorker = false
    /// Every device call made from the control queue goes through this gate (bounded wait, see `DeviceGate`).
    let gate: DeviceGate
    /// Last known state of the destination volume (free space), refreshed through the gate; never read live
    /// while building a snapshot.
    var liveVolume: VolumeInfo?
    var sleeping = false
    var sleepingSince: Date?
    var shuttingDown = false
    private var started = false
    var spaceExhaustedAt: Date?
    var spaceAtExhaustion: Int64 = 0
    var lostBackoff: TimeInterval = 0
    var deviceRetryAt: Date?
    var lastReconcileAt = Date()
    var lastRetentionAt = Date.distantPast
    var lastDeviceRecheck = Date.distantPast
    /// Readable from any thread without touching the control queue (the UI must never wait for it).
    private let policyMirror = OSAllocatedUnfairLock(initialState: MassDeletionPolicy.default)
    /// Issues that were due when the current retry job started (progress guarantee).
    var retryingIssues = Set<String>()
    var notifiedIssues = Set<String>()
    var lastNotified: [String: Date] = [:]
    var startupWarning: String?
    var watcher: FSEventsWatcher?
    private var systemMonitor: SystemEventsMonitor?
    var healthTimer: DispatchSourceTimer?
    var wakeTimer: DispatchSourceTimer?
    var wakeAt: Date?
    var publishScheduled = false
    /// Whether any interface is on screen (main window or menu bar panel). When nothing is visible, the
    /// 4×/s progress refresh during jobs stops; state changes and the 30 s heartbeat are still published
    /// (the menu bar icon and the liveness check depend on them). Engine behavior does not depend on it.
    var interfaceVisible = true

    private let storeWarning: String?
    /// Persisted progress of each running audit at its start (the totals of earlier, interrupted runs).
    var auditBase: [Int: AuditProgress] = [:]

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

    func updateActivityAssertion() {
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
    func deviceNotResponding(_ context: String) {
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
    func refreshVolumeList() {
        let list = env.volumes
        if let v = gate.run({ list() }) { volumes = v } else { deviceNotResponding("volume list") }
    }

    /// Delivers a system event as if it came from NSWorkspace (tests and diagnostics).
    func simulate(_ event: SystemEvent) { control.async { [self] in handle(event) } }

    /// Test hook: wait until the control queue has processed everything submitted so far.
    public func drainControl() { control.sync {} }

    /// Test/diagnostic hook: the current snapshot, built synchronously.
    public func currentSnapshot() -> StatusSnapshot { control.sync { buildSnapshot() } }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
