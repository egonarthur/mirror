import Foundation

extension MirrorService {
    /// Authorization, destination changes and resuming a folder require a durable choice first.
    func commitConfig(_ change: (inout AppConfig) -> Void) -> Bool {
        var next = config
        change(&next)
        do {
            try saveConfig(next)
            config = next
            return true
        } catch {
            return false
        }
    }

    /// A pause, disconnection or newly observed disk identity takes effect even if storage is unavailable.
    /// Keep the current state and retry on the next health check.
    func persistCurrentConfig() {
        do {
            try saveConfig()
        } catch {
            configNeedsRetry = true
        }
    }

    func registerFolder(_ mapping: FolderMapping, review: Bool = false) -> Bool {
        guard commitConfig({ next in
            next.folders.append(mapping)
            if review { next.foldersUnderReview = (next.foldersUnderReview ?? []) + [mapping.id] }
        }) else { return false }
        runtime[mapping.id] = FolderRuntime()
        return true
    }

    func saveConfig(_ candidate: AppConfig? = nil) throws {
        dispatchPrecondition(condition: .onQueue(control))
        do {
            try configStore.save(candidate ?? config)
            configNeedsRetry = false
            if configSaveWarning != nil { configSaveWarning = nil; publishSoon() }
        } catch {
            let warning = candidate == nil || configNeedsRetry
                ? "Não foi possível salvar os ajustes no Mac. O Mirror tentará novamente. Se fechar o app agora, as alterações podem ser perdidas."
                : "Não foi possível salvar os ajustes no Mac. A alteração foi cancelada. Tente novamente."
            if configSaveWarning != warning {
                configSaveWarning = warning
                store.tech(.error, "config", "save failed: \(error)")
                store.record(ActivityEntry(kind: .failed, result: .failed, message: warning))
                publishSoon()
            }
            throw error
        }
    }
}
