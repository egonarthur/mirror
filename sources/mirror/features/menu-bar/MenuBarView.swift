import MirrorPresentation
import SwiftUI
import MirrorCore

struct MenuBarView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let snap = model.snapshot
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                SnapshotStatusSymbol(snapshot: snap, size: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text(Presentation.statusTitle(snap)).font(.headline)
                    Text(Presentation.statusMessage(snap)).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }

            if let p = snap.progress {
                VStack(alignment: .leading, spacing: 4) {
                    if let item = p.currentItem { Text(item).font(.caption).lineLimit(1).truncationMode(.middle) }
                    if let f = p.currentItemFraction { ProgressView(value: f).controlSize(.small) }
                    else { ProgressView().progressViewStyle(.linear).controlSize(.small) }
                }
            }

            Divider()

            if Presentation.setupStep(snap) == nil {
                VStack(alignment: .leading, spacing: 6) {
                    info("externaldrive", deviceLine(snap))
                    info("clock", "Última passada: \(Fmt.relative(snap.lastSuccessfulSync).lowercased())")
                    if snap.pendingOperations > 0 { info("tray", "\(snap.pendingOperations) \(snap.pendingOperations == 1 ? "operação pendente" : "operações pendentes")") }
                    if !model.activeIssues.isEmpty { info("exclamationmark.triangle", "\(model.activeIssues.count) \(model.activeIssues.count == 1 ? "item precisa" : "itens precisam") de atenção", tint: .orange) }
                }
            } else {
                MenuButton(title: Presentation.setupStep(snap) == .source ? "Adicionar pasta de origem…" : "Selecionar dispositivo…",
                           symbol: Presentation.statusSymbol(snap)) {
                    NSApp.setActivationPolicy(.regular)
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                    if Presentation.setupStep(snap) == .source { model.beginAddFolders() } else { model.section = .overview }
                }
            }
            Divider()

            VStack(spacing: 2) {
                MenuButton(title: "Abrir o Mirror", symbol: "macwindow") {
                    NSApp.setActivationPolicy(.regular)
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                }
                MenuButton(title: "Sincronizar agora", symbol: "arrow.triangle.2.circlepath") { model.syncNow() }
                    .disabled(!Presentation.canSync(snap))
                MenuButton(title: snap.isPaused ? "Retomar sincronização" : "Pausar sincronização",
                           symbol: snap.isPaused ? "play" : "pause") { model.togglePause() }
                    .disabled(snap.device == nil || snap.folders.isEmpty)
                Divider().padding(.vertical, 4)
                MenuButton(title: "Encerrar o Mirror", symbol: "power") { NSApp.terminate(nil) }
                Text(Presentation.setupStep(snap) == nil
                     ? "Fechar a janela mantém o espelhamento ativo. Encerrar interrompe-o."
                     : "Conclua a configuração pela janela do Mirror.")
                    .font(.caption2).foregroundStyle(.tertiary).padding(.horizontal, 8)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(14)
        .frame(width: 300)
    }

    private func deviceLine(_ snap: StatusSnapshot) -> String {
        guard let d = snap.device else { return "Nenhum dispositivo escolhido" }
        let name = d.volume?.name ?? d.name
        guard d.isConnected, let v = d.volume else { return "\(name) · \(Presentation.connectionLabel(snap))" }
        return "\(name) — \(Fmt.bytes(v.availableCapacity)) livres"
    }

    private func info(_ symbol: String, _ text: String, tint: Color = .secondary) -> some View {
        Label(text, systemImage: symbol).font(.caption).foregroundStyle(tint).lineLimit(2)
    }
}

private struct MenuButton: View {
    var title: String
    var symbol: String
    var action: () -> Void
    @State private var hover = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(hover && enabled ? Color.accentColor.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}
