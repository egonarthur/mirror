import Foundation

/// Overall state shown in the menu bar and the overview. Ordered from most to least urgent.
public enum OverallStatus: String, Sendable, Hashable {
    case notConfigured, critical, attention, paused, waitingDevice, initialCopy, syncing, preparing, waitingFile, partial, noFolders, synced
    /// A folder is being changed continuously: it is synced when the changes stop, or once an hour (1.5.0).
    case changing

    public var title: String {
        switch self {
        case .notConfigured: return "Escolha um dispositivo"
        case .critical: return "Atenção necessária"
        case .attention: return "Atenção necessária"
        case .paused: return "Sincronização pausada"
        case .waitingDevice: return "Aguardando dispositivo"
        case .initialCopy: return "Realizando primeira cópia"
        case .syncing: return "Sincronizando"
        case .preparing: return "Preparando sincronização"
        case .waitingFile: return "Aguardando arquivo"
        case .changing: return "Pasta em alteração contínua"
        case .partial: return "Sincronizado parcialmente"
        case .noFolders: return "Nenhuma pasta selecionada"
        case .synced: return "Tudo sincronizado"
        }
    }

    public var symbol: String {
        switch self {
        case .notConfigured: return "externaldrive.badge.plus"
        case .critical: return "exclamationmark.octagon.fill"
        case .attention: return "exclamationmark.triangle.fill"
        case .paused: return "pause.circle.fill"
        case .waitingDevice: return "externaldrive.badge.xmark"
        case .initialCopy, .syncing, .preparing: return "arrow.triangle.2.circlepath"
        case .waitingFile: return "clock.fill"
        case .changing: return "clock.arrow.circlepath"
        case .partial: return "checkmark.circle.badge.questionmark"
        case .noFolders: return "folder.badge.plus"
        case .synced: return "checkmark.circle.fill"
        }
    }

    /// Menu bar template symbol.
    public var menuBarSymbol: String {
        switch self {
        case .synced: return "externaldrive.fill.badge.checkmark"
        case .initialCopy, .syncing, .preparing, .waitingFile, .changing: return "arrow.triangle.2.circlepath.circle"
        case .waitingDevice, .notConfigured: return "externaldrive.badge.questionmark"
        case .paused: return "pause.circle"
        case .attention, .critical, .partial: return "exclamationmark.triangle"
        case .noFolders: return "externaldrive"
        }
    }

    public var isActive: Bool { self == .initialCopy || self == .syncing || self == .preparing }
}

public enum FolderStatus: String, Sendable, Hashable {
    case synced, syncing, initialCopy, pending, waitingDevice, waitingFile, paused, sourceUnavailable, needsConfirmation, attention, partial
    /// Not yet authorized on the current device (1.0.6).
    case awaitingAuthorization
    /// Changed continuously on a large scale: synced when the changes stop, or once an hour (1.5.0).
    case changing

    public var title: String {
        switch self {
        case .synced: return "Sincronizada"
        case .syncing: return "Sincronizando"
        case .initialCopy: return "Primeira cópia"
        case .pending: return "Preparando"
        case .waitingDevice: return "Aguardando dispositivo"
        case .waitingFile: return "Aguardando arquivo"
        case .paused: return "Pausada"
        case .sourceUnavailable: return "Origem indisponível"
        case .needsConfirmation: return "Confirmação necessária"
        case .attention: return "Atenção necessária"
        case .partial: return "Sincronizada parcialmente"
        case .awaitingAuthorization: return "Aguardando autorização"
        case .changing: return "Em alteração contínua"
        }
    }

    public var symbol: String {
        switch self {
        case .synced: return "checkmark.circle.fill"
        case .syncing, .initialCopy, .pending: return "arrow.triangle.2.circlepath"
        case .waitingDevice: return "externaldrive.badge.xmark"
        case .waitingFile: return "clock"
        case .paused: return "pause.circle"
        case .sourceUnavailable: return "folder.badge.questionmark"
        case .needsConfirmation, .attention: return "exclamationmark.triangle.fill"
        case .partial: return "checkmark.circle.badge.questionmark"
        case .awaitingAuthorization: return "lock.circle"
        case .changing: return "clock.arrow.circlepath"
        }
    }
}

public enum DeviceState: Sendable, Equatable {
    case notConfigured
    case disconnected
    case ready(DestinationContext)
    case problem(DestinationProblem)
}

public struct FolderSnapshot: Sendable, Hashable, Identifiable {
    public var id: UUID
    public var name: String
    public var sourcePath: String
    public var destinationPath: String?
    public var exclusions: [String]
    public var status: FolderStatus
    public var statusDetail: String?
    public var fileCount: Int
    public var totalBytes: Int64
    public var lastSuccess: Date?
    public var initialDone: Bool
    public var isPaused: Bool
    public var issueCount: Int
    public var heldDeletion: HeldDeletion?
    public var sourceReplaced: Bool
    /// Destination relative to the device root (1.0.5).
    public var relativeDestination: String = ""
    public var mirrorsVolumeRoot = false
    /// The destination folder is no longer the one the copy was made in and holds files: nothing is done until
    /// the user decides (1.0.5).
    public var destinationReplaced = false
    /// Estimated space of this copy on the device (from the last complete pass).
    public var destinationEstimate: Int64?

    public init(id: UUID, name: String, sourcePath: String, destinationPath: String?, exclusions: [String], status: FolderStatus, statusDetail: String?, fileCount: Int, totalBytes: Int64, lastSuccess: Date?, initialDone: Bool, isPaused: Bool, issueCount: Int, heldDeletion: HeldDeletion?, sourceReplaced: Bool) {
        self.id = id
        self.name = name
        self.sourcePath = sourcePath
        self.destinationPath = destinationPath
        self.exclusions = exclusions
        self.status = status
        self.statusDetail = statusDetail
        self.fileCount = fileCount
        self.totalBytes = totalBytes
        self.lastSuccess = lastSuccess
        self.initialDone = initialDone
        self.isPaused = isPaused
        self.issueCount = issueCount
        self.heldDeletion = heldDeletion
        self.sourceReplaced = sourceReplaced
    }
}

public struct DeviceSnapshot: Sendable, Hashable {
    public var name: String
    public var isConnected: Bool
    public var volume: VolumeInfo?
    public var problem: DestinationProblem?
    public var rootPath: String?
    /// Default folder for new copies, relative to the device root ("" = root) (1.0.5).
    public var defaultFolder: String = "Mirror"
    /// Name of the device's own Mirror folder.
    public var rootName: String = "Mirror"
    public var storage: StorageSummary?

    public init(name: String, isConnected: Bool, volume: VolumeInfo?, problem: DestinationProblem?, rootPath: String?) {
        self.name = name
        self.isConnected = isConnected
        self.volume = volume
        self.problem = problem
        self.rootPath = rootPath
    }
}

public struct ProgressSnapshot: Sendable, Hashable {
    public var folderName: String?
    public var phase: JobProgress.Phase
    public var currentItem: String?
    public var currentItemFraction: Double?
    public var itemsDone: Int
    public var bytesDone: Int64
    /// Bytes already written of the item being copied (not yet counted in `bytesDone`). Lets the interface
    /// measure the transfer rate while a large file is copied.
    public var bytesInFlight: Int64 = 0

    public init(folderName: String?, phase: JobProgress.Phase, currentItem: String?, currentItemFraction: Double?, itemsDone: Int, bytesDone: Int64) {
        self.folderName = folderName
        self.phase = phase
        self.currentItem = currentItem
        self.currentItemFraction = currentItemFraction
        self.itemsDone = itemsDone
        self.bytesDone = bytesDone
    }
}

public struct StatusSnapshot: Sendable, Hashable {
    public var overall: OverallStatus
    public var message: String
    public var device: DeviceSnapshot?
    public var folders: [FolderSnapshot]
    public var issues: [Issue]
    public var progress: ProgressSnapshot?
    public var lastSuccessfulSync: Date?
    public var pendingOperations: Int
    public var isPaused: Bool
    public var syncedFileCount: Int
    public var availableVolumes: [VolumeInfo]
    public var spaceExhausted: Bool
    public var auditRunning: Bool
    public var lastAudit: Date?
    public var startupWarning: String?
    /// Waiting for the device because the user ejected it (shown as such, never as an error).
    public var deviceEjected = false

    /// Headline shown in the menu bar and the overview.
    public var title: String {
        if overall == .waitingDevice { return deviceEjected ? "Dispositivo ejetado" : "Dispositivo desconectado" }
        return overall.title
    }

    public static let empty = StatusSnapshot(overall: .preparing, message: "Iniciando…", device: nil, folders: [], issues: [],
                                             progress: nil, lastSuccessfulSync: nil, pendingOperations: 0, isPaused: false,
                                             syncedFileCount: 0, availableVolumes: [], spaceExhausted: false, auditRunning: false,
                                             lastAudit: nil, startupWarning: nil)

    public init(overall: OverallStatus, message: String, device: DeviceSnapshot?, folders: [FolderSnapshot], issues: [Issue], progress: ProgressSnapshot?, lastSuccessfulSync: Date?, pendingOperations: Int, isPaused: Bool, syncedFileCount: Int, availableVolumes: [VolumeInfo], spaceExhausted: Bool, auditRunning: Bool, lastAudit: Date?, startupWarning: String?) {
        self.overall = overall
        self.message = message
        self.device = device
        self.folders = folders
        self.issues = issues
        self.progress = progress
        self.lastSuccessfulSync = lastSuccessfulSync
        self.pendingOperations = pendingOperations
        self.isPaused = isPaused
        self.syncedFileCount = syncedFileCount
        self.availableVolumes = availableVolumes
        self.spaceExhausted = spaceExhausted
        self.auditRunning = auditRunning
        self.lastAudit = lastAudit
        self.startupWarning = startupWarning
    }
}

/// Result of trying to add a folder.
public enum AddFolderResult: Sendable, Hashable {
    case added(name: String)
    case rejected(path: String, reason: String)
    /// The device already holds a mirror of this same source path (e.g. after reinstalling). Ask the user.
    case needsAdoptionConsent(path: String, existingName: String, itemCount: Int)
    /// The chosen destination folder already has files (1.0.5): nothing was added. Ask the user, showing the plan.
    case needsDestinationConsent(DestinationPlan)
}

/// Delivers user notifications. Implemented by the app layer.
public protocol MirrorNotifier: Sendable {
    func notify(id: String, title: String, body: String)
}
