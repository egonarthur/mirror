import Foundation

public enum ActivityKind: String, Sendable, Codable, CaseIterable {
    case copied, updated, deleted, moved, renamed, dirCreated, dirDeleted, metadata
    case deviceConnected, deviceDisconnected
    case syncStarted, syncCompleted, syncResumed
    case waiting, failed, issueResolved
    case deletionHeld, deletionConfirmed
    case integrity, info

    /// Label for filters (pt-BR).
    public var label: String {
        switch self {
        case .copied: return "Cópia"
        case .updated: return "Atualização"
        case .deleted: return "Exclusão"
        case .moved: return "Movimentação"
        case .renamed: return "Renomeação"
        case .dirCreated: return "Pasta criada"
        case .dirDeleted: return "Pasta excluída"
        case .metadata: return "Metadados"
        case .deviceConnected: return "Dispositivo conectado"
        case .deviceDisconnected: return "Dispositivo desconectado"
        case .syncStarted: return "Sincronização iniciada"
        case .syncCompleted: return "Sincronização concluída"
        case .syncResumed: return "Sincronização retomada"
        case .waiting: return "Aguardando"
        case .failed: return "Falha"
        case .issueResolved: return "Pendência resolvida"
        case .deletionHeld: return "Exclusões retidas"
        case .deletionConfirmed: return "Exclusões confirmadas"
        case .integrity: return "Integridade"
        case .info: return "Informação"
        }
    }

    /// Groups for the operation-type filter.
    public static let fileOperations: [ActivityKind] = [.copied, .updated, .deleted, .moved, .renamed, .dirCreated, .dirDeleted, .metadata]
}

public enum ActivityResult: String, Sendable, Codable, CaseIterable {
    case started, completed, interrupted, failed, info

    public var label: String {
        switch self {
        case .started: return "Iniciada"
        case .completed: return "Concluída"
        case .interrupted: return "Interrompida"
        case .failed: return "Malsucedida"
        case .info: return "Informativa"
        }
    }
}

public struct ActivityEntry: Sendable, Identifiable, Hashable {
    public var id: Int64
    public var timestamp: Date
    public var kind: ActivityKind
    public var result: ActivityResult
    public var folderID: UUID?
    public var folderName: String?
    public var fileName: String?
    public var relativePath: String?
    public var sourcePath: String?
    public var destinationPath: String?
    public var size: Int64?
    public var message: String
    public var attempts: Int?
    public var durationMs: Int?

    public init(id: Int64 = 0, timestamp: Date = Date(), kind: ActivityKind, result: ActivityResult,
                folderID: UUID? = nil, folderName: String? = nil, fileName: String? = nil,
                relativePath: String? = nil, sourcePath: String? = nil, destinationPath: String? = nil,
                size: Int64? = nil, message: String, attempts: Int? = nil, durationMs: Int? = nil) {
        self.id = id
        self.timestamp = timestamp
        self.kind = kind
        self.result = result
        self.folderID = folderID
        self.folderName = folderName
        self.fileName = fileName
        self.relativePath = relativePath
        self.sourcePath = sourcePath
        self.destinationPath = destinationPath
        self.size = size
        self.message = message
        self.attempts = attempts
        self.durationMs = durationMs
    }
}

public struct ActivityFilter: Sendable, Hashable {
    public var from: Date?
    public var to: Date?
    public var folderID: UUID?
    public var fileQuery: String?
    public var kinds: Set<ActivityKind>?
    public var results: Set<ActivityResult>?
    public var limit: Int

    public init(from: Date? = nil, to: Date? = nil, folderID: UUID? = nil, fileQuery: String? = nil,
                kinds: Set<ActivityKind>? = nil, results: Set<ActivityResult>? = nil, limit: Int = 500) {
        self.from = from
        self.to = to
        self.folderID = folderID
        self.fileQuery = fileQuery
        self.kinds = kinds
        self.results = results
        self.limit = limit
    }
}

public enum TechLevel: String, Sendable { case debug, info, warning, error }

public struct TechLogEntry: Sendable, Hashable, Identifiable {
    public var id: Int64
    public var timestamp: Date
    public var level: String
    public var category: String
    public var message: String
}

/// A per-item problem that is tracked until resolved.
public struct Issue: Sendable, Hashable, Identifiable {
    public var id: String { "\(folderID.uuidString)|\(relativePath)" }
    public var folderID: UUID
    public var relativePath: String
    public var kind: FailureClass
    public var message: String
    public var errno: Int32
    public var attempts: Int
    public var firstSeen: Date
    public var lastAttempt: Date
    public var nextRetry: Date?

    public init(folderID: UUID, relativePath: String, kind: FailureClass, message: String, errno: Int32,
                attempts: Int, firstSeen: Date, lastAttempt: Date, nextRetry: Date?) {
        self.folderID = folderID
        self.relativePath = relativePath
        self.kind = kind
        self.message = message
        self.errno = errno
        self.attempts = attempts
        self.firstSeen = firstSeen
        self.lastAttempt = lastAttempt
        self.nextRetry = nextRetry
    }

    /// Whether this issue should be surfaced as "needs attention" rather than "pending".
    public var needsAttention: Bool { RetryPolicy.needsAttention(kind: kind, attempts: attempts, since: firstSeen) }

    /// Message for the interface: a file that has been changing for hours gets an explanation of what is
    /// happening and what the user can do.
    public var displayMessage: String {
        if kind == .busy, needsAttention {
            return "Este arquivo está sendo alterado continuamente há mais de \(Int(RetryPolicy.busyAttentionAfter / 3600)) horas, provavelmente por um aplicativo aberto. A cópia anterior foi preservada; ele será copiado assim que ficar estável. Fechar o aplicativo que o utiliza resolve."
        }
        return message
    }
}
