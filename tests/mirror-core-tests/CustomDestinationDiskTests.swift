import Foundation
import Testing
@testable import MirrorCore

extension ServiceHarness {
    func plan(_ paths: [String], _ choice: DestinationChoice) -> [DestinationPlan] {
        let sem = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var out: [DestinationPlan] = []
        service.planDestinations(paths, choice: choice) { out = $0; sem.signal() }
        sem.wait()
        return out
    }

    func add(_ requests: [FolderRequest]) -> [AddFolderResult] {
        let sem = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var out: [AddFolderResult] = []
        service.addFolders(requests) { out = $0; sem.signal() }
        sem.wait()
        return out
    }

    func planChange(_ id: UUID, _ choice: DestinationChoice) -> DestinationChangePlan? {
        let sem = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var out: DestinationChangePlan?
        service.planDestinationChange(id, choice: choice) { out = $0; sem.signal() }
        sem.wait()
        return out
    }

    func change(_ id: UUID, _ choice: DestinationChoice, accept: Bool = false, reuse: Bool = false) -> String? {
        let sem = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var out: String?
        service.changeDestination(id, choice: choice, acceptExisting: accept, reuseCopy: reuse) { out = $0; sem.signal() }
        sem.wait()
        return out
    }

    func setDefault(_ rel: String?) -> String? {
        let sem = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var out: String?
        service.setDefaultFolder(rel) { out = $0; sem.signal() }
        sem.wait()
        return out
    }

    /// A source folder of its own next to the harness's main one.
    func makeSource(_ name: String) -> String {
        let p = base + "/Origem/" + name
        try! FileManager.default.createDirectory(atPath: p, withIntermediateDirectories: true)
        return DestinationGuard.realPath(p)!
    }

    func put(_ path: String, _ content: String) {
        try! FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try! content.write(toFile: path, atomically: false, encoding: .utf8)
        let t = Date().addingTimeInterval(-60).timeIntervalSince1970
        var times = [timespec(tv_sec: Int(t), tv_nsec: 0), timespec(tv_sec: Int(t), tv_nsec: 0)]
        utimensat(AT_FDCWD, path, &times, 0)
    }

    var config: AppConfig { ConfigStore(directory: URL(fileURLWithPath: base + "/support")).load().0 }
}

private let customDiskTests = ProcessInfo.processInfo.environment["MIRROR_DISK_TESTS"] != nil

@Suite("Destinos personalizados com imagens de disco (1.0.5)", .serialized, .enabled(if: customDiskTests))
struct CustomDestinationDiskTests {

    @Test("Raiz, pasta escolhida e Mirror ao mesmo tempo; nada fora das pastas autorizadas muda", .timeLimit(.minutes(3)))
    func rootCustomAndMultiple() throws {
        let h = try ServiceHarness()
        let img = try DiskImage(fs: "APFS", name: "MirrorCD-\(Int.random(in: 1000...9999))", in: h.base)
        let mp = img.mountPath!
        // Files of the user on the device, before Mirror is used.
        h.put(mp + "/leia-me.txt", "pessoal")
        h.put(mp + "/Pessoal/foto.txt", "pessoal")
        h.put(mp + "/Backup/antigo.txt", "pessoal")
        h.put(mp + "/TrabalhoX/y.txt", "pessoal")
        symlink(mp + "/Pessoal", mp + "/Atalho")
        h.volumes.set([mp])
        h.service.start()
        h.choose(mp)
        h.waitFor("ready") { $0.device?.isConnected == true }
        let before = outsideFingerprint(mp, managed: ["Trabalho", "Backup/Fotos", "Mirror/Notas"])

        let fotos = h.makeSource("Fotos"), notas = h.makeSource("Notas")
        for i in 0..<10 { h.write("t\(i).txt", "trabalho \(i)") }
        h.put(fotos + "/f.txt", "foto")
        h.put(notas + "/n.txt", "nota")

        // Root: the final path is shown before anything is written.
        let rootPlan = h.plan([h.source], DestinationChoice(base: ""))
        #expect(rootPlan.first?.state == .willCreate)
        #expect(rootPlan.first?.displayPath == mp + "/Trabalho")
        #expect(!FileManager.default.fileExists(atPath: mp + "/Trabalho"), "planning writes nothing")
        // A link on the device is never a destination.
        #expect(h.plan([fotos], DestinationChoice(base: "Atalho")).first?.problem != nil)

        #expect(h.add([FolderRequest(path: h.source, choice: DestinationChoice(base: ""))]) == [.added(name: "Trabalho")])
        #expect(h.add([FolderRequest(path: fotos, choice: DestinationChoice(base: "Backup"))]) == [.added(name: "Fotos")])
        #expect(h.add([FolderRequest(path: notas)]) == [.added(name: "Notas")])
        let snap = h.waitFor("all synced") { $0.overall == .synced && $0.folders.count == 3 }
        #expect(FileManager.default.fileExists(atPath: mp + "/Trabalho/t9.txt"))
        #expect(FileManager.default.fileExists(atPath: mp + "/Backup/Fotos/f.txt"))
        #expect(FileManager.default.fileExists(atPath: mp + "/Mirror/Notas/n.txt"))
        #expect(Set(snap.folders.compactMap(\.destinationPath)) == [mp + "/Trabalho", mp + "/Backup/Fotos", mp + "/Mirror/Notas"])

        // Legitimate deletion in the source, then a full pass.
        try FileManager.default.removeItem(atPath: h.source + "/t0.txt")
        #expect(h.waitForFile(mp + "/Trabalho/t0.txt", exists: false))
        h.service.syncNow()
        h.waitFor("synced again") { $0.overall == .synced }
        #expect(outsideFingerprint(mp, managed: ["Trabalho", "Backup/Fotos", "Mirror/Notas"]) == before,
                "nothing outside the authorized folders changed")

        // Persistence: the marker registers each place; the configuration keeps 1.0.4's form for Mirror/Notas.
        let marker = DestinationValidator.readMarker(volumePath: mp, rootName: "Mirror")!
        #expect(Set(marker.folders.map { $0.relativeDestination(rootName: "Mirror") }) == ["Trabalho", "Backup/Fotos", "Mirror/Notas"])
        #expect(h.config.folders.first { $0.sourcePath == notas }?.destinationPath == nil)
        #expect(h.config.folders.allSatisfy { $0.destinationStamp != nil })

        // Storage: estimates from the last passes, consistent with the device's figures.
        let storage = h.waitFor("storage") { ($0.device?.storage?.managedEstimate ?? 0) > 0 }.device!.storage!
        #expect(storage.managedEstimate + storage.otherEstimate + storage.free <= storage.capacity + 1)
        #expect(storage.sourcesBytes > 0)

        // Default folder for new copies.
        #expect(h.setDefault("Backup") == nil)
        let musica = h.makeSource("Musica")
        #expect(h.plan([musica], .deviceDefault).first?.relativePath == "Backup/Musica")
        #expect(h.setDefault("Trabalho") != nil, "a mirrored copy is never a default folder")
        #expect(h.setDefault("Nao Existe") != nil)

        // Survives a relaunch.
        try h.relaunch()
        h.waitFor("synced after relaunch") { $0.overall == .synced && $0.device?.isConnected == true }
        #expect(Set(h.service.currentSnapshot().folders.compactMap(\.destinationPath)) == [mp + "/Trabalho", mp + "/Backup/Fotos", mp + "/Mirror/Notas"])
        h.service.stop()
    }

    @Test("Pasta ocupada, duplicados, sobreposições e nomes incompatíveis (exFAT)", .timeLimit(.minutes(3)))
    func occupiedAndConflicts() throws {
        let h = try ServiceHarness()
        let img = try DiskImage(fs: "ExFAT", name: "MCD\(Int.random(in: 100...999))", in: h.base)
        let mp = img.mountPath!
        h.put(mp + "/Dados/a.txt", "do usuário")
        try FileManager.default.createDirectory(atPath: mp + "/Vazia", withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: mp + "/.oculta", withIntermediateDirectories: true)
        h.volumes.set([mp])
        h.service.start()
        h.choose(mp)
        h.waitFor("ready") { $0.device?.isConnected == true }
        h.write("t.txt", "t")
        let fotos = h.makeSource("Fotos")
        h.put(fotos + "/f.txt", "f")
        let before = outsideFingerprint(mp, managed: ["Dados/Trabalho"])

        // Occupied folder: never used without consent; a free subfolder is suggested.
        let direct = DestinationChoice(base: "Dados", direct: true)
        let occupied = h.plan([h.source], direct).first!
        #expect(occupied.state == .occupied(items: 1))
        #expect(occupied.suggestion == DestinationChoice(base: "Dados", direct: false))
        let refused = h.add([FolderRequest(path: h.source, choice: direct)])
        guard case .needsDestinationConsent = refused.first else { Issue.record("expected consent request: \(refused)"); return }
        #expect(h.config.folders.isEmpty)
        #expect(h.add([FolderRequest(path: h.source, choice: occupied.suggestion!)]) == [.added(name: "Trabalho")])
        h.waitFor("synced") { $0.overall == .synced }
        #expect(FileManager.default.fileExists(atPath: mp + "/Dados/Trabalho/t.txt"))

        // Conflicts with the existing association.
        let p = { (c: DestinationChoice) in h.plan([fotos], c).first!.problem }
        #expect(p(DestinationChoice(base: "Dados/Trabalho", direct: true))?.contains("já é usado") == true)
        #expect(p(DestinationChoice(base: "dados/TRABALHO", direct: true))?.contains("já é usado") == true, "same folder, other case")
        #expect(p(DestinationChoice(base: "Dados/Trabalho")) != nil, "inside another copy")
        #expect(p(DestinationChoice(base: "Dados", direct: true))?.contains("contém") == true)
        #expect(p(DestinationChoice(base: "Mirror", direct: true)) != nil)
        #expect(p(DestinationChoice(base: "", direct: true)) != nil, "never the whole device")
        #expect(p(DestinationChoice(base: ".oculta")) != nil)
        #expect(p(DestinationChoice(base: "Nao Existe")) != nil)

        // Two sources with the same name added together never share a folder.
        let outra = h.base + "/Outra/Fotos"
        try FileManager.default.createDirectory(atPath: outra, withIntermediateDirectories: true)
        let batch = h.plan([fotos, outra], DestinationChoice(base: "Vazia"))
        #expect(batch.map(\.relativePath) == ["Vazia/Fotos", "Vazia/Fotos (2)"])

        // Names the format refuses are adapted.
        let colon = h.makeSource("Notas: 2026")
        #expect(h.plan([colon], DestinationChoice(base: "Vazia")).first?.relativePath == "Vazia/Notas- 2026")

        // Explicit consent: the existing files are kept until the user confirms deletions.
        #expect(h.add([FolderRequest(path: fotos, choice: direct, acceptExisting: false)]).first.map { if case .rejected = $0 { return true }; return false } == true,
                "Dados now contains a mirrored copy: refused")
        let vazia = DestinationChoice(base: "Vazia", direct: true)
        h.put(mp + "/Vazia/meu.txt", "meu")
        #expect(h.plan([fotos], vazia).first?.state == .occupied(items: 1))
        #expect(h.add([FolderRequest(path: fotos, choice: vazia, acceptExisting: true)]) == [.added(name: "Vazia")])
        let snap = h.waitFor("held") { $0.folders.contains { $0.heldDeletion != nil } }
        #expect(FileManager.default.fileExists(atPath: mp + "/Vazia/meu.txt"), "kept until confirmed")
        #expect(h.waitForFile(mp + "/Vazia/f.txt"))
        _ = snap
        #expect(outsideFingerprint(mp, managed: ["Dados/Trabalho", "Vazia"]).filter { !$0.key.hasPrefix("Vazia") } ==
                before.filter { !$0.key.hasPrefix("Vazia") })
        h.service.stop()
    }

    @Test("Alterar destino preserva a cópia antiga; remover a associação preserva os arquivos", .timeLimit(.minutes(3)))
    func changeDestination() throws {
        let h = try ServiceHarness()
        let img = try DiskImage(fs: "APFS", name: "MirrorCH-\(Int.random(in: 1000...9999))", in: h.base)
        let mp = img.mountPath!
        try FileManager.default.createDirectory(atPath: mp + "/Novo", withIntermediateDirectories: true)
        h.volumes.set([mp])
        h.service.start()
        for i in 0..<20 { h.write("d/f\(i).txt", "conteúdo \(i)") }
        h.choose(mp)
        #expect(h.add(h.source) == [.added(name: "Trabalho")])
        let id = h.waitFor("synced") { $0.overall == .synced }.folders[0].id
        let oldCopy = Sandbox.fingerprint(mp + "/Mirror/Trabalho")

        // Into its own copy: refused.
        #expect(h.planChange(id, DestinationChoice(base: "Mirror/Trabalho", direct: true))?.plan.problem != nil)
        #expect(h.planChange(id, DestinationChoice(base: "Mirror/Trabalho"))?.plan.problem != nil)

        let plan = h.planChange(id, DestinationChoice(base: "Novo"))!
        #expect(plan.plan.state == .willCreate && plan.plan.displayPath == mp + "/Novo/Trabalho")
        #expect(plan.oldDisplayPath == mp + "/Mirror/Trabalho")
        #expect(plan.canReuseCopy)
        #expect(plan.sourceBytes > 0)
        let copiedBefore = h.service.store.activities(ActivityFilter(kinds: [.copied], limit: 10_000)).count
        #expect(h.change(id, DestinationChoice(base: "Novo"), reuse: true) == nil)
        h.waitFor("synced in new place") { $0.overall == .synced && $0.folders[0].destinationPath == mp + "/Novo/Trabalho" }
        #expect(Sandbox.fingerprint(mp + "/Novo/Trabalho").count == oldCopy.count)
        #expect(h.service.store.activities(ActivityFilter(kinds: [.copied], limit: 10_000)).count == copiedBefore, "reused: nothing copied again")
        #expect(Sandbox.fingerprint(mp + "/Mirror/Trabalho") == oldCopy, "old copy untouched")

        // Again, without reuse, to the root.
        #expect(h.change(id, DestinationChoice(base: ""), reuse: false) == nil)
        h.waitFor("synced at root") { $0.overall == .synced && $0.folders[0].destinationPath == mp + "/Trabalho" }
        let second = Sandbox.fingerprint(mp + "/Novo/Trabalho")

        // Changes reach only the current place.
        try FileManager.default.removeItem(atPath: h.source + "/d/f0.txt")
        #expect(h.waitForFile(mp + "/Trabalho/d/f0.txt", exists: false))
        #expect(FileManager.default.fileExists(atPath: mp + "/Novo/Trabalho/d/f0.txt"))
        #expect(FileManager.default.fileExists(atPath: mp + "/Mirror/Trabalho/d/f0.txt"))

        // Removing the association keeps every copy.
        h.service.removeFolder(id)
        h.waitFor("removed") { $0.folders.isEmpty }
        try FileManager.default.removeItem(atPath: h.source + "/d")
        Thread.sleep(forTimeInterval: 2)
        #expect(FileManager.default.fileExists(atPath: mp + "/Trabalho/d/f1.txt"))
        #expect(Sandbox.fingerprint(mp + "/Novo/Trabalho") == second)
        #expect(Sandbox.fingerprint(mp + "/Mirror/Trabalho") == oldCopy)
        h.service.stop()
    }

    @Test("Desconexão durante cópia em destino personalizado, outro ponto de montagem e dispositivo errado", .timeLimit(.minutes(4)))
    func disconnectRemountAndImpostor() throws {
        let h = try ServiceHarness()
        let name = "MirrorDR-\(Int.random(in: 1000...9999))"
        let img = try DiskImage(fs: "APFS", name: name, sizeMB: 700, in: h.base)
        let mp = img.mountPath!
        h.put(mp + "/Pessoal/a.txt", "pessoal")
        h.volumes.set([mp])
        h.service.start()
        h.choose(mp)
        h.waitFor("ready") { $0.device?.isConnected == true }
        for i in 0..<5 { h.write("p\(i).txt", "\(i)") }
        let big = h.source + "/grande.bin"
        FileManager.default.createFile(atPath: big, contents: Data(repeating: 7, count: 300 << 20))
        let before = outsideFingerprint(mp, managed: ["Trabalho"])
        #expect(h.add([FolderRequest(path: h.source, choice: DestinationChoice(base: ""))]) == [.added(name: "Trabalho")])
        let during = h.waitFor("copying the big file") { ($0.progress?.currentItem?.contains("grande") ?? false) }
        #expect(during.overall != .synced, "pulled out in the middle of the copy")

        // Pulled out in the middle.
        img.detach()
        h.volumes.set([])
        h.service.simulate(.volumeUnmounted(mp))
        h.waitFor("waiting") { $0.overall == .waitingDevice }

        // Wrong device with the same name and a folder at the same place: never touched.
        let impostor = try DiskImage(fs: "APFS", name: name, in: h.base)
        h.put(impostor.mountPath! + "/Trabalho/dele.txt", "outro dispositivo")
        let impostorBefore = Sandbox.fingerprint(impostor.mountPath!)
        h.volumes.set([impostor.mountPath!])
        h.service.simulate(.volumeMounted(impostor.mountPath!))
        Thread.sleep(forTimeInterval: 2)
        #expect(h.service.currentSnapshot().overall == .waitingDevice)
        #expect(Sandbox.fingerprint(impostor.mountPath!) == impostorBefore)
        impostor.detach()

        // Back, mounted somewhere else.
        let other = h.base + "/montagem-2"
        try FileManager.default.createDirectory(atPath: other, withIntermediateDirectories: true)
        try img.attach(at: other)
        let mp2 = img.mountPath!
        #expect(mp2 != mp)
        h.volumes.set([mp2])
        h.service.simulate(.volumeMounted(mp2))
        h.waitFor("resynced", timeout: 90) { $0.overall == .synced && $0.device?.isConnected == true }
        #expect(FileManager.default.fileExists(atPath: mp2 + "/Trabalho/p4.txt"))
        var st = stat()
        #expect(stat(mp2 + "/Trabalho/grande.bin", &st) == 0 && st.st_size == 300 << 20)
        #expect(outsideFingerprint(mp2, managed: ["Trabalho"]) == before, "nothing outside the managed folder changed")
        let leftovers = (try? FileManager.default.contentsOfDirectory(atPath: mp2 + "/Mirror/.mirror/tmp")) ?? []
        #expect(leftovers.isEmpty, "no partial files left: \(leftovers)")
        h.service.stop()
        img.detach()
    }

    @Test("Destino substituído fora do app, uso consentido e dispositivo cheio", .timeLimit(.minutes(3)))
    func replacedAndFull() throws {
        let h = try ServiceHarness()
        let img = try DiskImage(fs: "APFS", name: "MirrorRF-\(Int.random(in: 1000...9999))", sizeMB: 60, in: h.base)
        let mp = img.mountPath!
        h.put(mp + "/Pessoal/a.txt", "pessoal")
        h.volumes.set([mp])
        h.service.start()
        h.choose(mp)
        h.waitFor("ready") { $0.device?.isConnected == true }
        h.write("a.txt", "a")
        #expect(h.add([FolderRequest(path: h.source, choice: DestinationChoice(base: ""))]) == [.added(name: "Trabalho")])
        h.waitFor("synced") { $0.overall == .synced }

        // Deleted and recreated outside the app with someone else's files.
        try FileManager.default.removeItem(atPath: mp + "/Trabalho")
        h.put(mp + "/Trabalho/alheio.txt", "de outra pessoa")
        h.write("b.txt", "b")
        h.service.syncNow()
        let snap = h.waitFor("replaced") { $0.folders.first?.destinationReplaced == true }
        #expect(snap.overall == .attention)
        #expect(try FileManager.default.contentsOfDirectory(atPath: mp + "/Trabalho") == ["alheio.txt"], "nothing changed in it")

        // The user accepts it: copies go in, and the foreign file waits for confirmation.
        h.service.useDestinationAnyway(snap.folders[0].id)
        h.waitFor("held") { $0.folders.first?.heldDeletion != nil }
        #expect(FileManager.default.fileExists(atPath: mp + "/Trabalho/alheio.txt"))
        #expect(FileManager.default.fileExists(atPath: mp + "/Trabalho/b.txt"))
        h.service.confirmDeletions(snap.folders[0].id)
        #expect(h.waitForFile(mp + "/Trabalho/alheio.txt", exists: false))

        // Device full: nothing outside is touched, nothing is deleted.
        let before = outsideFingerprint(mp, managed: ["Trabalho"])
        FileManager.default.createFile(atPath: h.source + "/enorme.bin", contents: Data(count: 90 << 20))
        h.service.syncNow()
        h.waitFor("full", timeout: 60) { $0.message.contains("sem espaço") || $0.issues.contains { $0.kind == .destinationFull } }
        #expect(FileManager.default.fileExists(atPath: mp + "/Trabalho/a.txt"))
        #expect(outsideFingerprint(mp, managed: ["Trabalho"]) == before)
        h.service.stop()
    }

    @Test("Atualização a partir da 1.0.4: mesmo destino, sem nova cópia, sem migração de arquivos", .timeLimit(.minutes(3)))
    func upgradeFrom104() throws {
        let h = try ServiceHarness()
        let img = try DiskImage(fs: "APFS", name: "MirrorUP-\(Int.random(in: 1000...9999))", in: h.base)
        let mp = img.mountPath!
        h.volumes.set([mp])
        h.service.start()
        for i in 0..<10 { h.write("u\(i).txt", "\(i)") }
        h.choose(mp)
        #expect(h.add(h.source) == [.added(name: "Trabalho")])
        h.waitFor("synced") { $0.overall == .synced }
        h.service.stop()

        // Rewrite the configuration and the marker exactly as 1.0.4 wrote them (no 1.0.5 keys).
        let cfg = h.config
        let f = cfg.folders[0], d = cfg.destination!
        let iso = ISO8601DateFormatter()
        let config: [String: Any] = [
            "version": 1,
            "destination": ["volumeUUID": d.volumeUUID as Any, "token": d.token.uuidString, "volumeName": d.volumeName,
                            "totalCapacity": d.totalCapacity, "fileSystem": d.fileSystem, "rootName": d.rootName],
            "folders": [["id": f.id.uuidString, "sourcePath": f.sourcePath, "sourceInode": f.sourceInode, "destinationName": f.destinationName,
                         "exclusions": [String](), "isPaused": false, "addedAt": iso.string(from: f.addedAt)]],
            "massDeletion": ["enabled": true, "maxFiles": 1000, "maxFraction": 0.5, "minimumMirrorSize": 20],
        ]
        try JSONSerialization.data(withJSONObject: config).write(to: URL(fileURLWithPath: h.base + "/support/config.json"))
        let marker: [String: Any] = ["app": "Mirror", "formatVersion": 1, "token": d.token.uuidString, "createdAt": iso.string(from: Date()),
                                     "folders": [["id": f.id.uuidString, "destinationName": f.destinationName, "sourcePath": f.sourcePath]]]
        try JSONSerialization.data(withJSONObject: marker).write(to: URL(fileURLWithPath: mp + "/Mirror/.mirror/volume.json"))
        let copy = Sandbox.fingerprint(mp + "/Mirror/Trabalho")
        var inodes: [String: ino_t] = [:]
        for name in copy.keys { var st = stat(); lstat(mp + "/Mirror/Trabalho/" + name, &st); inodes[name] = st.st_ino }
        let copiedBefore = h.service.store.activities(ActivityFilter(kinds: [.copied, .updated, .deleted], limit: 10_000)).count

        try h.relaunch()
        let snap = h.waitFor("synced after upgrade") { $0.overall == .synced && $0.device?.isConnected == true }
        #expect(snap.folders.first?.destinationPath == mp + "/Mirror/Trabalho")
        #expect(Sandbox.fingerprint(mp + "/Mirror/Trabalho") == copy, "no file rewritten")
        for (name, ino) in inodes { var st = stat(); lstat(mp + "/Mirror/Trabalho/" + name, &st); #expect(st.st_ino == ino) }
        #expect(h.service.store.activities(ActivityFilter(kinds: [.copied, .updated, .deleted], limit: 10_000)).count == copiedBefore)
        let upgraded = h.config.folders[0]
        #expect(upgraded.destinationPath == nil && upgraded.destinationName == "Trabalho")
        #expect(upgraded.destinationStamp != nil, "identity recorded on first pass")
        #expect(FileManager.default.subpaths(atPath: mp)?.contains { $0.hasPrefix("Trabalho") } == false, "nothing created at the root")
        h.service.stop()
    }
}

@Suite("Autorização por dispositivo e espaço (1.0.6)", .serialized, .enabled(if: customDiskTests))
struct DeviceAuthorizationDiskTests {

    @Test("Conectar ou escolher outro dispositivo nunca copia pastas sem autorização; cada dispositivo tem suas associações",
          .timeLimit(.minutes(4)))
    func perDeviceAuthorization() throws {
        let h = try ServiceHarness()
        let a = try DiskImage(fs: "APFS", name: "MirrorA-\(Int.random(in: 1000...9999))", in: h.base)
        let b = try DiskImage(fs: "APFS", name: "MirrorB-\(Int.random(in: 1000...9999))", in: h.base)
        let other = try DiskImage(fs: "ExFAT", name: "OUT\(Int.random(in: 100...999))", in: h.base)
        let ma = a.mountPath!, mb = b.mountPath!, mo = other.mountPath!
        h.put(mb + "/Pessoal/b.txt", "pessoal")
        h.put(mo + "/Mirror/x.txt", "pen-drive de outra finalidade")
        h.volumes.set([ma])
        h.service.start()
        h.write("t.txt", "t")
        let fotos = h.makeSource("Fotos")
        h.put(fotos + "/f.txt", "f")
        h.choose(ma)
        #expect(h.add([FolderRequest(path: h.source)]) == [.added(name: "Trabalho")])
        #expect(h.add([FolderRequest(path: fotos, choice: DestinationChoice(base: ""))]) == [.added(name: "Fotos")])
        h.waitFor("synced on A") { $0.overall == .synced && $0.folders.count == 2 }

        // Other devices connected for other purposes: never touched, even one with a "Mirror" folder.
        let otherBefore = Sandbox.fingerprint(mo)
        let bBefore = Sandbox.fingerprint(mb)
        h.volumes.set([ma, mb, mo])
        h.service.simulate(.volumeMounted(mb))
        h.service.simulate(.volumeMounted(mo))
        h.service.syncNow()
        h.waitFor("synced with others connected") { $0.overall == .synced }
        #expect(Sandbox.fingerprint(mo) == otherBefore)
        #expect(Sandbox.fingerprint(mb) == bBefore)

        // The user chooses B: the device is authorized, the folders are not.
        h.choose(mb)
        let snap = h.waitFor("awaiting on B") { s in s.device?.isConnected == true && s.folders.allSatisfy { $0.status == .awaitingAuthorization } }
        #expect(snap.overall == .attention)
        #expect(snap.folders.allSatisfy { $0.destinationPath == nil })
        h.write("novo.txt", "n", age: 5)
        h.service.syncNow()
        Thread.sleep(forTimeInterval: 2)
        let onB = (FileManager.default.subpaths(atPath: mb) ?? []).filter { !$0.hasPrefix("Mirror/.mirror") && !$0.hasPrefix(".") }
        #expect(Set(onB) == ["Pessoal", "Pessoal/b.txt", "Mirror"], "nothing copied without authorization: \(onB)")
        #expect(DestinationValidator.readMarker(volumePath: mb, rootName: "Mirror")?.folders.isEmpty == true, "not registered on B")

        // Authorizing one folder on B (its own place there); the other stays waiting.
        let trabalho = snap.folders.first { $0.name == "Trabalho" }!.id
        let plan = h.planChange(trabalho, DestinationChoice(base: "Pessoal"))!
        #expect(plan.oldDisplayPath.isEmpty && !plan.canReuseCopy, "no old copy on B")
        #expect(h.change(trabalho, DestinationChoice(base: "Pessoal")) == nil)
        h.waitFor("Trabalho on B") { s in s.folders.first { $0.id == trabalho }?.status == .synced }
        #expect(FileManager.default.fileExists(atPath: mb + "/Pessoal/Trabalho/novo.txt"))
        #expect(!FileManager.default.fileExists(atPath: mb + "/Fotos"))
        #expect(h.service.currentSnapshot().folders.first { $0.name == "Fotos" }?.status == .awaitingAuthorization)

        // Back to A: both were authorized there and keep their places; nothing new is created on A's root.
        h.choose(ma)
        let back = h.waitFor("back on A") { s in s.overall == .synced && s.folders.allSatisfy { $0.status == .synced } }
        #expect(Set(back.folders.compactMap(\.destinationPath)) == [ma + "/Mirror/Trabalho", ma + "/Fotos"])
        #expect(FileManager.default.fileExists(atPath: ma + "/Mirror/Trabalho/novo.txt"))
        #expect(Sandbox.fingerprint(mo) == otherBefore)
        h.service.stop()
    }

    @Test("Primeira cópia: espaço do Mirror, falta copiar e livre após concluir, sem varreduras extras", .timeLimit(.minutes(3)))
    func storageDuringFirstCopy() throws {
        let h = try ServiceHarness()
        let img = try DiskImage(fs: "APFS", name: "MirrorST-\(Int.random(in: 1000...9999))", sizeMB: 900, in: h.base)
        let mp = img.mountPath!
        h.volumes.set([mp])
        h.service.start()
        h.choose(mp)
        h.waitFor("ready") { $0.device?.isConnected == true }
        let total: Int64 = 60 * (10 << 20)
        for i in 0..<60 {
            let p = h.source + "/f\(i).bin"
            FileManager.default.createFile(atPath: p, contents: Data(repeating: UInt8(i), count: 10 << 20))
            let t = Date().addingTimeInterval(-60).timeIntervalSince1970
            var times = [timespec(tv_sec: Int(t), tv_nsec: 0), timespec(tv_sec: Int(t), tv_nsec: 0)]
            utimensat(AT_FDCWD, p, &times, 0)
        }
        #expect(h.add([FolderRequest(path: h.source)]) == [.added(name: "Trabalho")])
        let id = h.waitFor("added") { $0.folders.count == 1 }.folders[0].id
        h.waitFor("estimate") { ($0.device?.storage?.pendingEstimate ?? 0) == total || $0.folders.first?.initialDone == true }
        // Interrupted first copy: what was written counts as Mirror's, the rest as still to copy.
        #expect(h.waitForFile(mp + "/Mirror/Trabalho/f3.bin"))
        h.service.setFolderPaused(id, true)
        let paused = h.waitFor("paused") { $0.folders.first?.status == .paused && $0.progress == nil }
        let copiedFiles = ((try? FileManager.default.contentsOfDirectory(atPath: mp + "/Mirror/Trabalho")) ?? []).filter { $0.hasSuffix(".bin") }.count
        if copiedFiles < 60, let st = paused.device?.storage {
            #expect(st.managedEstimate >= Int64(copiedFiles) * (10 << 20))
            #expect(st.pendingEstimate == total - st.managedEstimate)
            #expect(st.freeAfterEstimate == st.free - st.pendingEstimate)
        } else {
            Issue.record("first copy finished before the pause (\(copiedFiles) files): partial state not exercised")
        }
        h.service.setFolderPaused(id, false)
        let done = h.waitFor("synced", timeout: 90) { $0.overall == .synced && ($0.device?.storage?.pendingEstimate ?? 1) == 0 }
        #expect((done.device?.storage?.managedEstimate ?? 0) >= total)
        h.service.stop()
    }
}
