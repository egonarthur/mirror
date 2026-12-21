import Foundation
import MirrorCore

/// Rules of the overview's central panel (1.4.0). Read-only: derived from the engine snapshot, never a separate state.
public extension Presentation {
    /// What the central gauge shows. A percentage only when a real total is known (first copies); an ordinary
    /// sync of changes has no total before it ends, so it shows what was already copied, not an invented percentage.
    enum Meter: Equatable, Sendable {
        /// First copies in progress (also when paused or interrupted): bytes written of the estimated total.
        case firstCopy(copied: Int64, total: Int64)
        /// A sync of changes in progress: items and bytes copied in this pass.
        case transfer(items: Int, bytes: Int64)
        /// The copies are up to date with the last complete passes.
        case complete(files: Int)
        /// Nothing reliable to show (device away, nothing configured, service silent).
        case unknown

        public var isComplete: Bool {
            if case .complete = self { return true }
            return false
        }

        public var fraction: Double? {
            switch self {
            case .firstCopy(let copied, let total): return total > 0 ? min(1, max(0, Double(copied) / Double(total))) : 0
            case .complete: return 1
            case .transfer, .unknown: return nil
            }
        }
    }

    /// Leave a short interval for the digits to settle before the next update.
    static func counterDuration(interval: TimeInterval) -> TimeInterval {
        min(0.3, max(0.1, interval * 0.8))
    }

    enum PrimaryAction: Equatable, Sendable { case pause, resume, syncNow, showDevice }

    /// Bytes written and total of every unfinished first copy on the connected device.
    static func firstCopyProgress(_ snapshot: StatusSnapshot) -> (copied: Int64, total: Int64)? {
        guard let storage = snapshot.device?.storage, snapshot.device?.isConnected == true else { return nil }
        let entries = storage.firstCopies.values.filter { $0.total > 0 }
        guard !entries.isEmpty else { return nil }
        return (entries.reduce(0) { $0 + $1.copied }, entries.reduce(0) { $0 + $1.total })
    }

    static func meter(_ snapshot: StatusSnapshot) -> Meter {
        guard snapshot.device?.isConnected == true, !snapshot.folders.isEmpty else { return .unknown }
        if let first = firstCopyProgress(snapshot), first.copied < first.total {
            return .firstCopy(copied: first.copied, total: first.total)
        }
        if let p = snapshot.progress { return .transfer(items: p.itemsDone, bytes: p.bytesDone + p.bytesInFlight) }
        switch snapshot.overall {
        case .synced where snapshot.folders.allSatisfy({ $0.status == .synced }): return .complete(files: snapshot.syncedFileCount)
        default: return .unknown
        }
    }

    /// Share of one folder's copy already on the device: first copy measured, otherwise complete after its first pass.
    static func folderFraction(_ folder: FolderSnapshot, storage: StorageSummary?) -> Double? {
        if let first = storage?.firstCopies[folder.id], first.total > 0 {
            return min(1, max(0, Double(first.copied) / Double(first.total)))
        }
        return folder.initialDone ? 1 : nil
    }

    static func heroTitle(_ snapshot: StatusSnapshot) -> String {
        switch snapshot.overall {
        case .initialCopy: return "Realizando a primeira cópia"
        case .syncing: return "Sincronizando arquivos"
        case .preparing: return "Verificando alterações"
        case .synced: return snapshot.folders.contains { $0.isPaused } ? "Pastas ativas sincronizadas" : "Tudo sincronizado"
        case .paused: return "Sincronização pausada"
        case .waitingFile: return "Aguardando um arquivo"
        case .changing: return "Pasta em alteração contínua"
        case .waitingDevice:
            let name = snapshot.device.map { $0.volume?.name ?? $0.name } ?? "Dispositivo"
            return name + (snapshot.deviceEjected ? " ejetado" : " desconectado")
        default: return statusTitle(snapshot)
        }
    }

    static func heroSubtitle(_ snapshot: StatusSnapshot) -> String {
        switch snapshot.overall {
        case .initialCopy: return "Copiando suas pastas para o dispositivo pela primeira vez."
        case .syncing: return "Copiando as alterações do Mac para o dispositivo."
        case .preparing: return "Comparando suas pastas com o dispositivo."
        case .synced: return "As alterações no Mac são espelhadas automaticamente."
        case .paused: return "Ao retomar, o espelho seguirá as alterações feitas no Mac."
        case .waitingFile: return "Um arquivo ainda está sendo salvo no Mac. A cópia continua em seguida."
        case .waitingDevice: return "Reconecte o dispositivo para continuar de onde parou."
        default: return snapshot.message
        }
    }

    /// Folders held by continuous changes that the hero does not mention because another state leads it
    /// (1.6.2): they get their own notice among the decisions.
    static func changingOutsideHero(_ snapshot: StatusSnapshot) -> [FolderSnapshot] {
        snapshot.overall == .changing ? [] : snapshot.folders.filter { $0.status == .changing && !$0.isPaused }
    }

    static func primaryAction(_ snapshot: StatusSnapshot) -> PrimaryAction? {
        guard let device = snapshot.device, !snapshot.folders.isEmpty else { return nil }
        if snapshot.isPaused { return .resume }
        if !device.isConnected || device.problem != nil { return .showDevice }
        if snapshot.overall.isActive || snapshot.overall == .waitingFile { return .pause }
        return canSync(snapshot) ? .syncNow : nil
    }

    /// Seconds left for the first copies at the measured rate. Nil without a reliable rate or a known total.
    static func secondsRemaining(_ snapshot: StatusSnapshot, bytesPerSecond: Double?) -> Double? {
        guard case .firstCopy(let copied, let total) = meter(snapshot), snapshot.overall.isActive,
              let rate = bytesPerSecond, rate >= 1024 else { return nil }
        return Double(total - copied) / rate
    }

    static func durationText(_ seconds: Double) -> String {
        let s = Int(seconds.rounded())
        if s < 60 { return "menos de 1 min" }
        if s < 3600 { return "\(s / 60) min \(String(format: "%02d", s % 60)) s" }
        if s < 86_400 { return "\(s / 3600) h \(String(format: "%02d", (s % 3600) / 60)) min" }
        return "\(s / 86_400) d \(s % 86_400 / 3600) h"
    }
}

/// Transfer rate measured from successive snapshots (bytes over elapsed time, smoothed). Starts over when the
/// running job changes, so a new folder's counters never look like a negative or a huge jump.
public struct TransferRate: Sendable {
    private var key: String?
    private var baseBytes: Int64 = 0
    private var baseTime: TimeInterval = 0
    public private(set) var bytesPerSecond: Double?

    public init() {}

    public mutating func record(job: String?, bytes: Int64, at time: TimeInterval) {
        guard let job else { self = TransferRate(); return }
        if job != key || bytes < baseBytes {
            key = job; baseBytes = bytes; baseTime = time
            return
        }
        let elapsed = time - baseTime
        guard elapsed >= 1 else { return }
        let instant = Double(bytes - baseBytes) / elapsed
        bytesPerSecond = bytesPerSecond.map { $0 * 0.6 + instant * 0.4 } ?? instant
        baseBytes = bytes; baseTime = time
    }
}
