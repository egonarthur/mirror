import Foundation

/// Derive the overall state independently of disk access and queue scheduling.
enum StatusBuilder {
    static func overall(config: AppConfig, folders: [FolderSnapshot], device: DeviceState, restoredFolders: Set<UUID>,
                        ejected: Bool, paused: Bool, spaceExhausted: Bool) -> (OverallStatus, String) {
        // Overall status: the most urgent condition wins. "Synced" only when nothing at all is pending.
        var overall: OverallStatus
        var message: String
        let statuses = folders.filter { !$0.isPaused }.map(\.status)
        if config.destination == nil {
            overall = .notConfigured; message = "Conecte um dispositivo externo e escolha-o como destino."
        } else if case .problem(let p) = device {
            overall = (p == .foreignMirror || p == .identityUncertain) ? .critical : .attention; message = p.message
        } else if case .disconnected = device {
            overall = .waitingDevice
            message = ejected ? "Dispositivo ejetado. Reconecte o dispositivo para voltar a usá-lo no Mirror."
                              : "Dispositivo desconectado. A sincronização será retomada automaticamente quando ele for reconectado."
        } else if paused {
            overall = .paused; message = "Nenhuma alteração será copiada até você retomar."
        } else if spaceExhausted {
            overall = .attention; message = "O dispositivo está sem espaço disponível."
        } else if config.folders.isEmpty {
            overall = .noFolders; message = "Adicione as pastas que deseja espelhar."
        } else if statuses.contains(.needsConfirmation) {
            let review = folders.contains { $0.status == .needsConfirmation && config.foldersUnderReview?.contains($0.id) == true }
            overall = .attention
            if folders.contains(where: { $0.status == .needsConfirmation && restoredFolders.contains($0.id) }) {
                message = "A configuração foi restaurada de uma cópia de segurança. Confira as exclusões antes de continuar."
            } else {
                message = review ? "Confira as exclusões antes de continuar o espelhamento desta pasta."
                                 : "Exclusões em grande quantidade aguardam sua confirmação."
            }
        } else if statuses.contains(.awaitingAuthorization) {
            overall = .attention; message = "Autorize as pastas neste dispositivo: nada é copiado para ele antes disso."
        } else if statuses.contains(.sourceUnavailable) {
            overall = .attention; message = "Uma pasta de origem não está acessível. Nenhuma cópia foi apagada."
        } else if statuses.contains(.attention) {
            overall = .attention; message = "Alguns arquivos precisam da sua atenção. Os demais continuam sendo sincronizados."
        } else if statuses.contains(.initialCopy) {
            overall = .initialCopy; message = "Copiando os arquivos pela primeira vez."
        } else if statuses.contains(.syncing) {
            overall = .syncing; message = "Copiando alterações para o dispositivo."
        } else if statuses.contains(.pending) {
            overall = .preparing; message = "Verificando as pastas."
        } else if statuses.contains(.changing) {
            overall = .changing; message = MirrorService.changingMessage(folders.filter { $0.status == .changing && !$0.isPaused }.map(\.name))
        } else if statuses.contains(.waitingFile) {
            overall = .waitingFile; message = "Aguardando o arquivo terminar de ser salvo."
        } else if statuses.contains(.partial) {
            overall = .partial; message = "Alguns arquivos estão temporariamente indisponíveis. Tentaremos novamente."
        } else if statuses.isEmpty {
            overall = .paused; message = "Todas as pastas estão pausadas."
        } else {
            overall = .synced; message = "Seus arquivos estão espelhados no dispositivo."
        }

        return (overall, message)
    }
}
