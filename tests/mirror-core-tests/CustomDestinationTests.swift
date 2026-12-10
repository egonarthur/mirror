import Foundation
import Testing
@testable import MirrorCore

/// Fingerprint of a whole "device" except the managed folders and the device's internal area: proves that
/// nothing outside what the user authorized changed.
func outsideFingerprint(_ volume: String, managed: [String], rootName: String = "Mirror") -> [String: String] {
    let skip = managed + [rootName + "/.mirror"]
    let system: Set<String> = [".Spotlight-V100", ".fseventsd", ".Trashes", ".TemporaryItems", ".DocumentRevisions-V100", ".DS_Store"]
    // Ancestors of a managed folder gain an entry when it is created: only their own date and size may change,
    // so they are compared by kind; everything else in them is compared byte for byte.
    let ancestors = Set(skip.flatMap { rel -> [String] in
        let parts = rel.split(separator: "/").map(String.init)
        return (1..<max(1, parts.count)).map { parts.prefix($0).joined(separator: "/") }
    })
    var out = Sandbox.fingerprint(volume).filter { rel, _ in
        if let first = rel.split(separator: "/").first, system.contains(String(first)) { return false }
        return !skip.contains { rel == $0 || rel.hasPrefix($0 + "/") }
    }
    for a in ancestors where out[a] != nil { out[a] = "ancestor directory" }
    return out
}

@Suite("Destinos personalizados: regras e motor (1.0.5)")
struct CustomDestinationRuleTests {

    // MARK: Rules

    @Test("Raiz, pasta Mirror, área interna, ocultas e pastas do sistema nunca são destino")
    func reservedPlaces() {
        let r = { (rel: String) in DestinationLayout.reservedProblem(rel, rootName: "Mirror", fsType: "apfs") }
        #expect(r("") != nil, "never the whole device root")
        #expect(r("/") != nil)
        #expect(r("Mirror") != nil)
        #expect(r("mirror") != nil, "case variant of the Mirror folder")
        #expect(r("Mirror/.mirror") != nil)
        #expect(r("Mirror/.mirror/tmp") != nil)
        #expect(r(".Trashes") != nil)
        #expect(r("System Volume Information") != nil)
        #expect(r("a/../b") != nil)
        #expect(r("Mirror/Projetos") == nil)
        #expect(r("Projetos") == nil)
        #expect(r("Backup Mac/Projetos 2026") == nil)
    }

    @Test("Nomes incompatíveis com o formato do dispositivo")
    func incompatibleNames() {
        #expect(DestinationLayout.nameProblem("a:b", fsType: "exfat") != nil)
        #expect(DestinationLayout.nameProblem("a?b", fsType: "msdos") != nil)
        #expect(DestinationLayout.nameProblem("termina.", fsType: "exfat") != nil)
        #expect(DestinationLayout.nameProblem("a:b", fsType: "apfs") == nil)
        #expect(DestinationLayout.nameProblem(String(repeating: "x", count: 256), fsType: "apfs") != nil)
        #expect(MirrorService.folderName(for: "/Users/x/Notas: 2026", fsType: "exfat") == "Notas- 2026")
        #expect(MirrorService.folderName(for: "/Users/x/fim.", fsType: "exfat") == "fim")
    }

    @Test("Conflitos: mesmo destino, sobreposição, maiúsculas e normalização Unicode")
    func conflicts() {
        let others: [(name: String, rel: String)] = [("Projetos", "Backup/Projetos")]
        #expect(DestinationLayout.conflict("Backup/Projetos", with: others)?.contains("já é usado") == true)
        #expect(DestinationLayout.conflict("backup/PROJETOS", with: others)?.contains("já é usado") == true)
        #expect(DestinationLayout.conflict("Backup/Projetos/sub", with: others)?.contains("dentro") == true)
        #expect(DestinationLayout.conflict("Backup", with: others)?.contains("contém") == true)
        #expect(DestinationLayout.conflict("Backup/Projetos 2", with: others) == nil)
        #expect(DestinationLayout.conflict("BackupX", with: others) == nil)
        let composed = "Caf\u{E9}", decomposed = "Cafe\u{301}"
        #expect(DestinationLayout.conflict(composed, with: [("Café", decomposed)]) != nil, "same name in NFC and NFD")
    }

    @Test("Um nível dentro da pasta Mirror é guardado exatamente como na 1.0.4")
    func assignment() {
        var m = FolderMapping(sourcePath: "/x/Trabalho", sourceInode: 1, destinationName: "")
        MirrorService.assign("Mirror/Trabalho", to: &m, rootName: "Mirror")
        #expect(m.destinationPath == nil && m.destinationName == "Trabalho")
        MirrorService.assign("Trabalho", to: &m, rootName: "Mirror")
        #expect(m.destinationPath == "Trabalho" && m.relativeDestination(rootName: "Mirror") == "Trabalho")
        MirrorService.assign("Mirror/Clientes/Trabalho", to: &m, rootName: "Mirror")
        #expect(m.destinationPath == "Mirror/Clientes/Trabalho")
    }

    @Test("Configuração e marcador gravados pela 1.0.4 continuam válidos e com o mesmo destino")
    func legacyConfiguration() throws {
        let id = UUID(), token = UUID()
        let config = """
        {
          "destination" : { "fileSystem" : "apfs", "rootName" : "Mirror", "token" : "\(token)", "totalCapacity" : 1000000,
                            "volumeName" : "SSD Externo", "volumeUUID" : "ABC" },
          "folders" : [ { "addedAt" : "2026-11-01T10:00:00Z", "destinationName" : "Projetos", "exclusions" : [ ],
                          "id" : "\(id)", "isPaused" : false, "sourceInode" : 42, "sourcePath" : "/Users/x/Projetos" } ],
          "massDeletion" : { "enabled" : true, "maxFiles" : 1000, "maxFraction" : 0.5, "minimumMirrorSize" : 20 },
          "version" : 1
        }
        """
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        let cfg = try dec.decode(AppConfig.self, from: Data(config.utf8))
        #expect(cfg.folders[0].destinationPath == nil)
        #expect(cfg.folders[0].destinationStamp == nil)
        #expect(cfg.folders[0].relativeDestination(rootName: "Mirror") == "Mirror/Projetos")
        #expect(cfg.destination?.defaultFolder == nil && cfg.destination?.defaultBase == "Mirror")
        // Saved again without the new keys while nothing changed: the file stays readable by 1.0.4.
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        let text = String(decoding: try enc.encode(cfg), as: UTF8.self)
        #expect(!text.contains("destinationPath") && !text.contains("defaultFolder") && !text.contains("destinationStamp"))
        #expect(!text.contains("awaitingAuthorization") && cfg.folders[0].isActive, "1.0.4 folders stay authorized")

        let marker = """
        { "app" : "Mirror", "createdAt" : "2026-11-01T10:00:00Z", "formatVersion" : 1, "token" : "\(token)",
          "folders" : [ { "destinationName" : "Projetos", "id" : "\(id)", "sourcePath" : "/Users/x/Projetos" } ] }
        """
        let m = try dec.decode(VolumeMarker.self, from: Data(marker.utf8))
        #expect(m.folders[0].relativeDestination(rootName: "Mirror") == "Mirror/Projetos")
    }

    // MARK: Guard

    @Test("A guarda limita cada tarefa à sua pasta (mais a área interna do Mirror)")
    func managedAreaGuard() throws {
        let s = try Sandbox()
        let fm = FileManager.default
        try fm.createDirectory(atPath: s.volume + "/Projetos/sub", withIntermediateDirectories: true)
        try fm.createDirectory(atPath: s.volume + "/Outros", withIntermediateDirectories: true)
        let ctx = s.ctx.managing(DestinationGuard.realPath(s.volume + "/Projetos")!)
        #expect(throws: SyncFailure.self) { try DestinationGuard.verifyDirectory(s.volume + "/Outros", ctx) }
        #expect(throws: SyncFailure.self) { try DestinationGuard.verifyDirectory(s.volume, ctx) }
        #expect(throws: SyncFailure.self) { try DestinationGuard.verifyDirectory(s.root, ctx) }
        try DestinationGuard.verifyDirectory(s.volume + "/Projetos/sub", ctx)
        try DestinationGuard.verifyDirectory(s.root + "/.mirror/tmp", ctx)
        #expect(throws: SyncFailure.self) { try DestinationGuard.verifyItem(s.volume + "/Projetos", ctx) }
        #expect(throws: SyncFailure.self) { try DestinationGuard.verifyManagedArea(s.ctx.managing(s.ctx.rootPath)) }
        #expect(throws: SyncFailure.self) { try DestinationGuard.verifyManagedArea(s.ctx.managing(s.ctx.internalDirectory)) }
        #expect(throws: SyncFailure.self) { try DestinationGuard.verifyManagedArea(s.ctx.managing(s.ctx.volumeRealPath)) }
        try DestinationGuard.verifyManagedArea(ctx)
    }

    // MARK: Engine

    @Test("Destino na raiz: só a pasta da associação muda; o restante do dispositivo fica intacto")
    func rootDestination() throws {
        let s = try Sandbox(name: "Projetos")
        s.folder.destinationPath = "Projetos"
        for i in 0..<20 { s.write("dir\(i % 3)/a\(i).txt", "conteúdo \(i)") }
        s.write("Outros/leia-me.txt", "pessoal", in: s.volume)
        s.write("solto.txt", "pessoal", in: s.volume)
        s.write("Mirror/Alheio/x.txt", "pessoal", in: s.volume)
        s.write("ProjetosX/y.txt", "pessoal", in: s.volume)
        let before = outsideFingerprint(s.volume, managed: ["Projetos"])

        var o = s.sync()
        #expect(o.end == .completed && o.copied == 20)
        #expect(o.destinationStamp != nil)
        #expect(s.mirror == s.ctx.volumeRealPath + "/Projetos")
        #expect(s.treesMatch().isEmpty)
        s.folder.destinationStamp = o.destinationStamp

        // Legitimate deletions and changes in the source are mirrored, only in the managed folder.
        s.remove("dir0")
        s.write("novo.txt", "novo")
        o = s.sync()
        #expect(o.deleted > 0 && o.copied == 1)
        #expect(o.destinationStamp == nil, "same directory: nothing new to record")
        #expect(s.treesMatch().isEmpty)
        #expect(outsideFingerprint(s.volume, managed: ["Projetos"]) == before, "nothing outside the managed folder changed")
    }

    @Test("Pasta-mãe inexistente: nada é criado (nem pastas intermediárias)")
    func parentMissing() throws {
        let s = try Sandbox()
        s.folder.destinationPath = "Nao/Existe/docs"
        s.write("a.txt")
        let o = s.sync()
        #expect(o.copied == 0)
        #expect(!FileManager.default.fileExists(atPath: s.volume + "/Nao"))
        #expect(s.store.issues(folderID: s.folder.id).first?.kind == .incompatible)
    }

    @Test("Links: destino ou caminho até ele passando por link nunca é seguido")
    func symlinkEscapes() throws {
        let s = try Sandbox()
        let fm = FileManager.default
        let outside = s.base + "/fora"
        try fm.createDirectory(atPath: outside, withIntermediateDirectories: true)
        s.write("a.txt", "x")
        s.write("sub/b.txt", "y")

        // The managed folder itself is a link to outside the device.
        symlink(outside, s.volume + "/docs")
        s.folder.destinationPath = "docs"
        var o = s.sync()
        #expect(o.copied == 0)
        #expect(try fm.contentsOfDirectory(atPath: outside).isEmpty)

        // A link in the path to the managed folder.
        symlink(outside, s.volume + "/Atalho")
        try fm.createDirectory(atPath: outside + "/docs", withIntermediateDirectories: true)
        s.folder.destinationPath = "Atalho/docs"
        o = s.sync()
        #expect(o.copied == 0)
        #expect(try fm.contentsOfDirectory(atPath: outside + "/docs").isEmpty)

        // A link inside the managed folder where the source has a directory: replaced, never written through.
        s.folder.destinationPath = "Real"
        try fm.createDirectory(atPath: s.volume + "/Real", withIntermediateDirectories: true)
        symlink(outside, s.volume + "/Real/sub")
        o = s.sync()
        #expect(o.destinationReplaced, "non-empty folder never adopted without consent")
        s.folder.destinationStamp = DestinationGuard.stamp(s.volume + "/Real") // the user accepted it
        o = s.sync()
        #expect(try fm.contentsOfDirectory(atPath: outside).sorted() == ["docs"], "nothing written through the link")
        #expect(s.treesMatch().isEmpty)
    }

    @Test("Pasta de destino substituída por outra com arquivos: nada é alterado")
    func replacedDestination() throws {
        let s = try Sandbox()
        s.folder.destinationPath = "Projetos"
        s.write("a.txt", "x")
        var o = s.sync()
        s.folder.destinationStamp = o.destinationStamp
        #expect(s.mirrorHas("a.txt"))

        // Replaced outside the app (deleted and recreated with someone else's files).
        try FileManager.default.removeItem(atPath: s.mirror)
        s.write("Projetos/alheio.txt", "de outra pessoa", in: s.volume)
        s.write("b.txt", "y")
        o = s.sync()
        #expect(o.destinationReplaced)
        #expect(o.copied == 0 && o.deleted == 0)
        #expect(s.mirrorNames() == ["alheio.txt"])

        // Recreated empty: it is safe to use it again.
        try FileManager.default.removeItem(atPath: s.mirror)
        try FileManager.default.createDirectory(atPath: s.mirror, withIntermediateDirectories: false)
        o = s.sync()
        #expect(!o.destinationReplaced && o.copied == 2)
        #expect(o.destinationStamp != nil && o.destinationStamp != s.folder.destinationStamp)
    }

    @Test("Pasta nova com arquivos alheios nunca é adotada sem consentimento")
    func neverAdoptsSilently() throws {
        let s = try Sandbox()
        s.folder.destinationPath = "Ocupada"
        s.write("Ocupada/pessoal.txt", "meu", in: s.volume)
        s.write("a.txt", "x")
        let o = s.sync()
        #expect(o.destinationReplaced)
        #expect(s.mirrorNames() == ["pessoal.txt"])
    }

    @Test("Barreira de exclusões em massa e falha de leitura também em destino personalizado")
    func massDeletionAndReadFailure() throws {
        let s = try Sandbox()
        s.folder.destinationPath = "Fora do Mirror/docs"
        try FileManager.default.createDirectory(atPath: s.volume + "/Fora do Mirror", withIntermediateDirectories: true)
        for i in 0..<50 { s.write("lote/f\(i).txt", "\(i)") }
        s.write("protegida/p.txt", "p")
        var o = s.sync()
        s.folder.destinationStamp = o.destinationStamp
        #expect(o.copied == 51)

        // Unreadable source directory: its copy is kept.
        chmod(s.source + "/protegida", 0)
        o = s.sync()
        #expect(s.mirrorHas("protegida/p.txt"))
        chmod(s.source + "/protegida", 0o755)

        // Mass deletion: held, nothing deleted.
        s.remove("lote")
        o = s.sync()
        #expect(o.heldDeletion != nil)
        #expect(s.mirrorNames("lote").count == 50)
    }

    @Test("Reaproveitar a cópia anterior não altera a cópia antiga (APFS)")
    func cloneKeepsOldCopy() throws {
        let s = try Sandbox()
        guard (try? URL(fileURLWithPath: s.volume).resourceValues(forKeys: [.volumeTypeNameKey]).volumeTypeName)?.lowercased() == "apfs" else { return }
        for i in 0..<10 { s.write("d/f\(i).txt", "\(i)") }
        var o = s.sync()
        let old = s.mirror
        let before = Sandbox.fingerprint(old)
        s.folder.destinationPath = "Novo"
        guard let stamp = DestinationOps.clonePreviousCopy(s.ctx, from: old, to: s.folder) else {
            Issue.record("clone failed"); return
        }
        s.folder.destinationStamp = stamp
        o = s.sync()
        #expect(o.copied == 0, "reused, nothing copied again")
        #expect(s.treesMatch().isEmpty)
        #expect(Sandbox.fingerprint(old) == before, "old copy untouched")
        // A clone interrupted before being moved into place is removed by the next full pass.
        try FileManager.default.createDirectory(atPath: s.root + "/.mirror/tmp/x.clone/a", withIntermediateDirectories: true)
        #expect(DestinationOps.cleanTemporaryFiles(s.ctx) == 1)
        #expect(!FileManager.default.fileExists(atPath: s.root + "/.mirror/tmp/x.clone"))
    }
}
