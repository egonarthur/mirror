import Foundation
import MirrorCore

/// Read-only presentation rules. No separate operational state and no filesystem queries.
public enum Presentation {
    public enum SetupStep: Equatable, Sendable { case source, destination }

    /// Configuration guidance, never a substitute for a real operational error or an active job.
    public static func setupStep(_ snapshot: StatusSnapshot) -> SetupStep? {
        guard snapshot.overall != .critical, snapshot.overall != .attention,
              snapshot.device?.problem == nil, snapshot.progress == nil else { return nil }
        if snapshot.device == nil { return .destination }
        if snapshot.folders.isEmpty { return snapshot.device?.isConnected == true ? .source : .destination }
        return nil
    }

    public static func statusTitle(_ snapshot: StatusSnapshot) -> String {
        switch setupStep(snapshot) {
        case .source: return "Adicione uma pasta de origem"
        case .destination: return "Selecione o dispositivo externo"
        case nil:
            if snapshot.overall == .waitingFile { return "Aguardando o arquivo terminar de ser salvo" }
            if snapshot.overall == .attention, snapshot.spaceExhausted, snapshot.device?.problem == nil {
                return "Espaço insuficiente"
            }
            return snapshot.title
        }
    }

    public static func statusSubtitle(_ snapshot: StatusSnapshot) -> String? {
        switch snapshot.overall {
        case .critical, .partial: return snapshot.message
        case .attention:
            return snapshot.spaceExhausted && snapshot.device?.problem == nil ? nil : snapshot.message
        default: return nil
        }
    }

    public static func statusSymbol(_ snapshot: StatusSnapshot) -> String {
        switch setupStep(snapshot) {
        case .source: return "folder.badge.plus"
        case .destination: return "externaldrive.badge.plus"
        case nil: return snapshot.overall.symbol
        }
    }

    public static func menuBarSymbol(_ snapshot: StatusSnapshot) -> String {
        setupStep(snapshot) == nil ? snapshot.overall.menuBarSymbol : statusSymbol(snapshot)
    }

    public static func destinationLabel(_ folder: FolderSnapshot, volumePath: String?) -> String {
        if folder.mirrorsVolumeRoot { return "Raiz do dispositivo · arquivos soltos" }
        guard folder.destinationPath != nil else { return "Destino ainda não autorizado" }
        if !folder.relativeDestination.isEmpty { return folder.relativeDestination }
        guard let path = folder.destinationPath else { return "Escolha um destino" }
        if let volumePath, path.hasPrefix(volumePath + "/") { return String(path.dropFirst(volumePath.count + 1)) }
        return (path as NSString).lastPathComponent
    }

    public static func connectionLabel(_ snapshot: StatusSnapshot) -> String {
        guard let device = snapshot.device else { return "Nenhum dispositivo selecionado" }
        if device.problem != nil { return "Verificação necessária" }
        if snapshot.deviceEjected { return "Ejetado · aguardando reconexão" }
        return device.isConnected ? "Conectado" : "Desconectado · aguardando reconexão"
    }

    /// Segments may come from different engine snapshots of capacity. Normalize only their geometry.
    public static func storageFractions(capacity: Int64, managed: Int64, other: Int64) -> (mirror: Double, other: Double) {
        guard capacity > 0 else { return (0, 0) }
        let mirror = min(1, max(0, Double(managed) / Double(capacity)))
        return (mirror, min(1 - mirror, max(0, Double(other) / Double(capacity))))
    }

    public static func canSync(_ snapshot: StatusSnapshot) -> Bool {
        snapshot.device?.isConnected == true && !snapshot.isPaused && snapshot.folders.contains {
            !$0.isPaused && $0.status != .awaitingAuthorization
        }
    }
}
