import Foundation
import os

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

    func addRequests(_ requests: [FolderRequest]) -> [AddFolderResult] {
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
    func recordDestinationState(_ f: FolderMapping, outcome: JobOutcome, rt: inout FolderRuntime) {
        rt.destinationReplaced = outcome.destinationReplaced
        guard let stamp = outcome.destinationStamp, let i = config.folders.firstIndex(where: { $0.id == f.id }),
              config.folders[i].destinationPath == f.destinationPath, config.folders[i].destinationName == f.destinationName,
              config.folders[i].destinationStamp != stamp else { return }
        config.folders[i].destinationStamp = stamp
        try? saveConfig()
        if case .ready(let ctx) = device { updateMarker(ctx) }
    }

    /// Space on the device, from the volume's figures and the last complete passes (no scan).
    func storageSummary(_ vol: VolumeInfo, folders: [FolderSnapshot]) -> StorageSummary {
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
