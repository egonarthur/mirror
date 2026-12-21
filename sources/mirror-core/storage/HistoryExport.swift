import Foundation

extension MirrorStore {
    public enum ExportFormat: Sendable { case csv, text }

    /// String API for short previews and callers that need the result in memory.
    public func export(_ filter: ActivityFilter, format: ExportFormat) -> String {
        let encoder = HistoryEncoder(format: format)
        return activities(filter).reversed().reduce(into: encoder.header) { $0 += encoder.line($1) }
    }

    public func exportTechLog() -> String {
        let iso = ISO8601DateFormatter()
        let rows = techEntries(limit: Self.techHardCap)
        return rows.reversed().reduce(into: rows.isEmpty ? "\n" : "") {
            $0 += "\(iso.string(from: $1.timestamp)) [\($1.level)] \($1.category): \($1.message)\n"
        }
    }

    public func export(_ filter: ActivityFilter, format: ExportFormat, to url: URL) throws {
        let encoder = HistoryEncoder(format: format)
        let (sql, params) = Self.activityQuery(filter, chronological: true)
        try writeHistory(to: url) { reader, append in
            try append(encoder.header)
            try reader.forEachRow(sql, params) { try append(encoder.line(Self.activityRow($0))) }
        }
    }

    public func exportTechLog(to url: URL) throws {
        let iso = ISO8601DateFormatter()
        try writeHistory(to: url) { reader, append in
            var empty = true
            try reader.forEachRow("SELECT ts, level, category, message FROM techlog ORDER BY id LIMIT ? OFFSET MAX(0, (SELECT COUNT(*) FROM techlog) - ?)",
                                  [.int(Int64(Self.techHardCap)), .int(Int64(Self.techHardCap))]) { row in
                empty = false
                let date = iso.string(from: Date(timeIntervalSince1970: row.double(0)))
                try append("\(date) [\(row.text(1) ?? "")] \(row.text(2) ?? ""): \(row.text(3) ?? "")\n")
            }
            if empty { try append("\n") }
        }
    }

    /// An independent WAL reader keeps formatting and file I/O off the store's serial queue.
    private func writeHistory(to url: URL, produce: (SQLiteDatabase, (String) throws -> Void) throws -> Void) throws {
        flush()
        let reader = try SQLiteDatabase(path: path, readOnly: true)
        let temporary = url.deletingLastPathComponent().appendingPathComponent(".mirror-\(UUID().uuidString).tmp")
        try Data().write(to: temporary, options: .withoutOverwriting)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let file = try FileHandle(forWritingTo: temporary)
        var buffer = Data()
        do {
            try produce(reader) { line in
                buffer.append(contentsOf: line.utf8)
                if buffer.count >= 64 * 1024 {
                    try file.write(contentsOf: buffer)
                    buffer.removeAll(keepingCapacity: true)
                }
            }
            try file.write(contentsOf: buffer)
            try file.close()
        } catch {
            try? file.close()
            throw error
        }
        guard rename(temporary.path, url.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }
}

private struct HistoryEncoder {
    let format: MirrorStore.ExportFormat
    private let iso = ISO8601DateFormatter()

    init(format: MirrorStore.ExportFormat) {
        self.format = format
        iso.timeZone = .current
    }

    var header: String {
        format == .csv ? "data_hora,operacao,resultado,pasta,arquivo,origem,destino,tamanho_bytes,mensagem,tentativas,duracao_ms\n" : ""
    }

    func line(_ r: ActivityEntry) -> String {
        switch format {
        case .csv:
            func esc(_ value: String?) -> String {
                guard let value else { return "" }
                return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
            }
            let fields = [esc(iso.string(from: r.timestamp)), esc(r.kind.label), esc(r.result.label), esc(r.folderName),
                          esc(r.fileName), esc(r.sourcePath), esc(r.destinationPath), r.size.map(String.init) ?? "",
                          esc(r.message), r.attempts.map(String.init) ?? "", r.durationMs.map(String.init) ?? ""]
            return fields.joined(separator: ",") + "\n"
        case .text:
            var line = "\(iso.string(from: r.timestamp))  [\(r.kind.label) · \(r.result.label)]  \(r.message)"
            if let source = r.sourcePath { line += "\n    origem: \(source)" }
            if let destination = r.destinationPath { line += "\n    destino: \(destination)" }
            return line + "\n"
        }
    }
}
