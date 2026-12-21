import Foundation

// Source validation and folder registration.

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
        guard registerFolder(mapping) else {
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

    static func nonEmptyCount(_ path: String) -> Int? {
        guard let listing = try? TreeScanner.list(path, side: .destination), !listing.entries.isEmpty else { return nil }
        return listing.entries.count
    }

    func afterFolderChange() {
        restartWatcher()
        publishSoon()
        kick()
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
            config.foldersUnderReview?.removeAll { $0 == id }
            restoredFolders.remove(id)
            runtime[id] = nil
            persistCurrentConfig()
            store.removeIssues(folderID: id)
            store.removeStats(folderID: id)
            store.setMeta(Self.auditKey(id), nil)
            store.setMeta(Self.auditDoneKey(id), nil)
            store.setMeta(Self.allocatedKey(id), nil)
            store.setMeta(Self.estimateKey(id), nil)
            store.setMeta(Self.copiedKey(id), nil)
            if case .ready(let ctx) = device { updateMarker(ctx) }
            store.record(ActivityEntry(kind: .info, result: .info, folderID: id, folderName: f.displayName,
                                       message: "\(f.displayName) foi removida do monitoramento. A cópia no dispositivo foi mantida."))
            afterFolderChange()
        }
    }

    public func setFolderPaused(_ id: UUID, _ paused: Bool) {
        control.async { [self] in
            guard let i = config.folders.firstIndex(where: { $0.id == id }) else { return }
            if paused {
                config.folders[i].isPaused = true
                persistCurrentConfig()
            } else {
                guard commitConfig({ $0.folders[i].isPaused = false }) else { return }
            }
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
            guard commitConfig({ $0.folders[i].exclusions = patterns }) else { return }
            if job?.folderID == id { job?.cancel.cancel(.configurationChanged) }
            runtime[id]?.needsFull = true
            store.tech(.info, "config", "exclusions of \(config.folders[i].displayName): \(patterns)")
            publishSoon(); kick()
        }
    }
}
