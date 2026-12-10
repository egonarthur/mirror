import Foundation

/// Where an error happened. The same errno means different things on each side.
public enum FailureSide: String, Sendable, Codable {
    case source, destination
}

/// Classification of a failure. Drives retry policy, scope of impact and user messaging.
public enum FailureClass: String, Sendable, Codable, CaseIterable {
    /// Item disappeared from the source. Not an error; re-plan.
    case sourceVanished
    /// File is being written / changed during copy. Retry soon.
    case busy
    /// Temporary condition. Retry with backoff.
    case transient
    /// Source item cannot be read due to permissions.
    case sourcePermission
    /// File exists only as a cloud placeholder (dataless). Never forced to download.
    case notMaterialized
    /// Item cannot be represented on the destination format (name, size, type).
    case incompatible
    /// Low-level I/O error. Possibly hardware.
    case ioError
    /// Destination is out of space. Global.
    case destinationFull
    /// Destination went away. Global.
    case destinationLost
    /// Destination became read-only. Global.
    case destinationReadOnly
    /// Something else.
    case unknown

    /// Global failures stop the whole job; per-item failures are isolated.
    public var isGlobal: Bool {
        switch self {
        case .destinationFull, .destinationLost, .destinationReadOnly: return true
        default: return false
        }
    }

    /// Whether an automatic retry makes sense.
    public var isRetryable: Bool {
        switch self {
        case .busy, .transient, .ioError, .unknown: return true
        case .sourcePermission, .notMaterialized, .incompatible: return false // re-evaluated on each reconciliation
        case .sourceVanished, .destinationFull, .destinationLost, .destinationReadOnly: return false
        }
    }
}

/// A classified failure of one operation.
public struct SyncFailure: Error, Sendable, Hashable, CustomStringConvertible {
    public var kind: FailureClass
    public var side: FailureSide
    public var errno: Int32
    /// Technical detail for the technical log. Never shown as the main UI message.
    public var detail: String
    /// Optional user-facing message override.
    public var userMessage: String?
    /// When the moment of the next useful attempt is known (a file saved less than 2 s ago can be copied
    /// once it is 2 s old), the retry is scheduled for it instead of the growing backoff (1.0.3).
    public var retryAfter: TimeInterval?

    public init(_ kind: FailureClass, side: FailureSide, errno: Int32 = 0, detail: String, userMessage: String? = nil,
                retryAfter: TimeInterval? = nil) {
        self.kind = kind
        self.side = side
        self.errno = errno
        self.detail = detail
        self.userMessage = userMessage
        self.retryAfter = retryAfter
    }

    public var description: String {
        let err = errno != 0 ? " errno=\(errno) (\(String(cString: strerror(errno))))" : ""
        return "[\(kind.rawValue)/\(side.rawValue)]\(err) \(detail)"
    }

    /// Plain-language message (pt-BR).
    public var message: String {
        if let userMessage { return userMessage }
        switch kind {
        case .sourceVanished: return "O arquivo foi movido ou excluído antes da cópia."
        case .busy: return "Aguardando o arquivo terminar de ser salvo."
        case .transient: return "Arquivo temporariamente indisponível. Tentaremos novamente."
        case .sourcePermission: return "Sem permissão para ler este item no Mac."
        case .notMaterialized: return "O arquivo não está baixado neste Mac (armazenamento em nuvem). A cópia existente foi preservada."
        case .incompatible: return "Este item não é compatível com o formato do dispositivo."
        case .ioError:
            return side == .destination ? "Erro de leitura ou gravação no dispositivo. Tentaremos novamente."
                                        : "Erro de leitura no Mac. Tentaremos novamente."
        case .destinationFull: return "O dispositivo está sem espaço disponível."
        case .destinationLost: return "Dispositivo desconectado. A sincronização será retomada automaticamente."
        case .destinationReadOnly: return "O dispositivo está protegido contra gravação."
        case .unknown: return "Não foi possível concluir a operação. Tentaremos novamente."
        }
    }

    /// Classifies an errno coming from a system call on the given side.
    public static func from(errno code: Int32, side: FailureSide, detail: String) -> SyncFailure {
        let kind: FailureClass
        switch (code, side) {
        case (ENOENT, .source), (ENOTDIR, .source): kind = .sourceVanished
        case (EACCES, .source), (EPERM, .source): kind = .sourcePermission
        case (EAGAIN, _), (EBUSY, _), (EINTR, _), (ETIMEDOUT, _), (EDEADLK, _), (ETXTBSY, _), (ENOMEM, _), (EMFILE, _), (ENFILE, _):
            kind = .transient
        case (ENOSPC, .destination), (EDQUOT, .destination): kind = .destinationFull
        case (EROFS, .destination): kind = .destinationReadOnly
        case (ENXIO, .destination), (ENODEV, .destination): kind = .destinationLost
        case (EINVAL, .destination), (EILSEQ, .destination), (ENAMETOOLONG, _), (EFBIG, .destination), (ENOTSUP, .destination):
            kind = .incompatible
        case (EIO, _): kind = .ioError
        case (ENOENT, .destination): kind = .transient // parent missing: re-plan on retry
        case (EACCES, .destination), (EPERM, .destination): kind = .transient // usually a locked file; handled by retry with unlock
        default: kind = .unknown
        }
        var message: String?
        if kind == .incompatible {
            switch code {
            case EFBIG: message = "O arquivo é grande demais para o formato do dispositivo."
            case ENAMETOOLONG: message = "O nome ou caminho é longo demais para o dispositivo."
            case EINVAL, EILSEQ: message = "O nome contém caracteres não aceitos pelo formato do dispositivo."
            default: break
            }
        }
        return SyncFailure(kind, side: side, errno: code, detail: detail, userMessage: message)
    }

    public static func current(side: FailureSide, _ detail: String) -> SyncFailure {
        from(errno: Foundation.errno, side: side, detail: detail)
    }
}
