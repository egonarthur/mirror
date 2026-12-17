import Foundation
import os

// Folders and the destination device: adding, removing, registering on the marker, validating.

extension MirrorService {
    // MARK: - Folders

    /// Checks a source folder: exists, readable, not already monitored, not inside another one, not on the device.
    func validateSource(_ rawPath: String) -> (accepted: SourceValidator.Accepted?, problem: String?) {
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

    func addFolder(_ rawPath: String, adoptExisting: Bool?) -> AddFolderResult {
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

    func afterFolderChange() {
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
    func updateMarker(_ ctx: DestinationContext) {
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

    func saveConfig() throws {
        do { try configStore.save(config) } catch {
            store.tech(.error, "config", "save failed: \(error)")
            store.record(ActivityEntry(kind: .failed, result: .failed, message: "Não foi possível salvar a configuração do Mirror no Mac. A alteração vale até o app ser fechado."))
            throw error
        }
    }

    // MARK: - Device

    func validateDevice(reason: String) {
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

    func handle(_ event: SystemEvent) {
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
}
