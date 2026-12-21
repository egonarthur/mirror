import Foundation
import Testing
@testable import MirrorCore

@Suite("Escopos, agendamento e persistência")
struct RefactoringTests {
    @Test("Cobertura por ancestrais equivale à comparação direta")
    func scopeIndex() {
        let paths = ["", "a", "ab", "a/b", "a/b/c", "a/bb", "ab/c", "📂/ação", "📂", "a/á"]
        let all = paths.flatMap { path in [true, false].map { SyncScope(path: path, recursive: $0) } }
        let dirty = Set(all)
        for seed in 0..<160 {
            let list = all.enumerated().compactMap { (($0.offset + 1) * (seed + 7) + seed) % 17 < 4 ? $0.element : nil }
            let index = ScopeIndex(list)
            let reduced = list.filter { item in !list.contains { $0 != item && $0.contains(item) } }
                .sorted { ($0.path.count, $0.path) < ($1.path.count, $1.path) }
            #expect(SyncScope.coalesce(list + list) == reduced)
            #expect(index.remaining(dirty) == dirty.filter { item in !list.contains { $0.contains(item) } })
            for path in paths {
                #expect(index.covers(issuePath: path) == list.contains { $0.covers(issuePath: path) })
            }
        }
    }

    @Test("Prioridades preservam a varredura completa e o evento mais antigo")
    func scheduler() {
        let now = Date()
        let a = FolderMapping(sourcePath: "/a", sourceInode: 1, destinationName: "a")
        let b = FolderMapping(sourcePath: "/b", sourceInode: 2, destinationName: "b")
        let scheduler = SyncScheduler(now: now, debounce: 2, maxDebounce: 10)
        var states = [a.id: MirrorService.FolderRuntime(), b.id: MirrorService.FolderRuntime()]
        func decision() -> SyncScheduler.Decision {
            scheduler.next(folders: [a,b], runtime: states, heldUntil: { _ in nil }, due: { _ in [] },
                           nextRetry: { _ in nil }, audit: { _ in false })
        }
        states[a.id]?.needsFull = false
        states[a.id]?.enqueue(.full, now: now.addingTimeInterval(-5))
        guard case .full(let full) = decision() else { Issue.record("faltou a varredura"); return }
        #expect(full.id == b.id)
        states[b.id]?.needsFull = false
        states[b.id]?.enqueue(.full, now: now.addingTimeInterval(-12))
        states[b.id]?.enqueue(.full, now: now)
        guard case .events(let first, _) = decision() else { Issue.record("faltou o evento"); return }
        #expect(first.id == b.id)
        states[a.id]?.dirty = []
        states[b.id] = .init(needsFull: false)
        states[b.id]?.enqueue(.full, now: now)
        guard case .idle(let wake) = decision() else { Issue.record("antecipou o evento"); return }
        #expect(wake == now.addingTimeInterval(2))
    }

    @Test("Limite de eventos aciona uma varredura completa")
    func boundedEvents() {
        var runtime = MirrorService.FolderRuntime(needsFull: false)
        let now = Date()
        for i in 0...SyncScheduler.dirtyLimit {
            runtime.enqueue(.init(path: String(i), recursive: false), now: now)
        }
        #expect(runtime.dirty.isEmpty && runtime.needsFull)
    }

    @Test("Leituras de estado refletem alterações e preservam pendências mais novas")
    func cachedStatus() throws {
        let s = try Sandbox()
        let store = s.store, id = s.folder.id
        let key = MirrorService.allocatedKey(id)
        #expect(store.statusData().issues.isEmpty)
        store.saveStats(folderID: id, .init(fileCount: 7))
        #expect(store.statusData().stats[id]?.fileCount == 7)
        store.setMeta(key, "42")
        #expect(store.statusData().storage[key] == 42)
        let failure = SyncFailure(.busy, side: .source, detail: "test")
        let old = store.upsertIssue(folderID: id, relativePath: "a", failure: failure).1
        #expect(store.statusData().counts[id] == 1)
        _ = store.upsertIssue(folderID: id, relativePath: "a", failure: failure)
        _ = store.upsertIssue(folderID: id, relativePath: "b", failure: failure)
        #expect(store.issues(folderID: id, limit: 1).count == 1)
        #expect(store.pruneKnown([old], folderID: id, scopes: [.full], keeping: []).isEmpty)
        #expect(store.statusData().byFolder[id]?.count == 2)
        #expect(store.pruneIssues(folderID: id, scopes: [.full], keeping: ["b"]).count == 1)
        #expect(store.statusData().issues.first?.relativePath == "b")
        store.removeIssues(folderID: id)
        store.removeStats(folderID: id)
        store.setMeta(key, nil)
        let final = store.statusData()
        #expect(final.counts.isEmpty && final.storage[key] == nil && final.stats[id] == nil)
    }

    @Test("Uma falha no meio da transação preserva todas as pendências")
    func rollback() throws {
        let s = try Sandbox()
        let id = s.folder.id
        let failure = SyncFailure(.transient, side: .source, detail: "test")
        for name in ["a", "b"] {
            _ = s.store.upsertIssue(folderID: id, relativePath: name, failure: failure)
        }
        let db = try SQLiteDatabase(path: s.base + "/test.sqlite")
        try db.execute("""
        CREATE TRIGGER reject_last BEFORE DELETE ON issues WHEN (SELECT count(*) FROM issues) = 1
        BEGIN SELECT RAISE(ABORT, 'simulated failure'); END
        """)
        #expect(s.store.pruneIssues(folderID: id, scopes: [.full], keeping: []).isEmpty)
        #expect(s.store.issues(folderID: id).count == 2)
        try db.execute("DROP TRIGGER reject_last")
        #expect(s.store.pruneIssues(folderID: id, scopes: [.full], keeping: []).count == 2)
    }

    @Test("Falha na leitura da exportação preserva o arquivo escolhido")
    func failedExport() throws {
        let s = try Sandbox()
        let url = URL(fileURLWithPath: s.base + "/history.csv")
        try "original".write(to: url, atomically: true, encoding: .utf8)
        let db = try SQLiteDatabase(path: s.base + "/test.sqlite")
        try db.execute("ALTER TABLE activity RENAME TO unavailable")
        #expect(throws: SQLiteError.self) {
            try s.store.export(ActivityFilter(), format: .csv, to: url)
        }
        let restored = try String(contentsOf: url, encoding: .utf8)
        #expect(restored == "original")
        let names = try FileManager.default.contentsOfDirectory(atPath: s.base)
        #expect(!names.contains { $0.hasPrefix(".mirror-") })
    }

    @Test("Exportação incremental mantém ordem, filtros, aspas e limite")
    func history() throws {
        let s = try Sandbox()
        let store = s.store
        let sameDate = Date()
        for i in 0..<650 {
            let message = "ação \(i) \"teste\"\n" + String(repeating: "x", count: 300)
            store.record(ActivityEntry(timestamp: sameDate, kind: .copied, result: .completed, folderID: s.folder.id,
                                       fileName: i.isMultiple(of: 2) ? "item%\(i)" : "outro", message: message))
            store.tech(.info, "test", message)
        }
        let url = URL(fileURLWithPath: s.base + "/export.txt")
        let filter = ActivityFilter(folderID: s.folder.id, fileQuery: "%", kinds: [.copied], results: [.completed], limit: 300)
        for format in [MirrorStore.ExportFormat.csv, .text] {
            try store.export(filter, format: format, to: url)
            let text = try String(contentsOf: url, encoding: .utf8)
            #expect(text == store.export(filter, format: format))
            #expect(text.contains("ação 648 ") && !text.contains("ação 48 "))
        }
        try store.exportTechLog(to: url)
        let text = try String(contentsOf: url, encoding: .utf8)
        #expect(text == store.exportTechLog())
    }

    @Test("Falha de gravação mantém a pausa e rejeita a retomada até conseguir persistir")
    func pausePersistence() throws {
        let h = try ServiceHarness(healthInterval: 0.5)
        h.service.start()
        _ = h.add(h.source)
        let id = try #require(h.service.currentSnapshot().folders.first?.id)
        let url = h.env.supportDirectory.appendingPathComponent("config.json")
        try FileManager.default.moveItem(at: url, to: url.appendingPathExtension("previous"))
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        h.service.setFolderPaused(id, true)
        #expect(h.service.currentSnapshot().folders.first?.isPaused == true)
        h.service.setFolderPaused(id, false)
        #expect(h.service.currentSnapshot().folders.first?.isPaused == true)
        try FileManager.default.removeItem(at: url)
        h.waitFor("gravação automática", timeout: 6) { $0.startupWarning == nil }
        try h.relaunch()
        #expect(h.service.currentSnapshot().folders.first?.isPaused == true)
    }
}
