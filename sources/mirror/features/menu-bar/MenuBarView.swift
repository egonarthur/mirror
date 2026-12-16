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
                MirrorMark(height: 20)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        StatusDot(kind: model.serviceUnresponsive ? .attention : snap.overall.dot, size: 6)
                        Text(Presentation.setupStep(snap) == nil ? Presentation.heroTitle(snap) : Presentation.statusTitle(snap))
                            .font(.system(size: 13, weight: .semibold))
                    }
                    if let subtitle = Presentation.statusSubtitle(snap) {
                        Text(subtitle).font(.system(size: 11)).foregroundStyle(MirrorPalette.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            if !model.serviceUnresponsive, Presentation.setupStep(snap) == nil {
                let meter = Presentation.meter(snap)
                if snap.progress != nil || meter.fraction.map({ $0 < 1 }) == true {
                    VStack(alignment: .leading, spacing: 5) {
                        MetalProgressBar(fraction: meter.fraction, height: 6, active: snap.overall.isActive && !snap.isPaused)
                        HStack {
                            Text(meterText(meter))
                            Spacer()
                            if let rate = model.transferRate.bytesPerSecond, snap.progress != nil {
                                Text(Fmt.bytes(Int64(rate)) + "/s")
                            }
                        }
                        .font(.system(size: 10, design: .monospaced)).foregroundStyle(MirrorPalette.muted)
                    }
                }
            }

            Divider()

            if Presentation.setupStep(snap) == nil {
                VStack(alignment: .leading, spacing: 6) {
                    info("externaldrive", deviceLine(snap))
                    if !snap.issues.isEmpty {
                        info("tray", snap.issues.count == 1 ? "1 item pendente" : "\(snap.issues.count) itens pendentes")
                    }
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

            }
        }
        .padding(16)
        .frame(width: 312)
        .background(MirrorPalette.canvas)
        .foregroundStyle(MirrorPalette.text)
        .tint(MirrorPalette.accent)
    }

    private func meterText(_ meter: Presentation.Meter) -> String {
        switch meter {
        case .firstCopy(let copied, let total):
            return "\(Int((Double(copied) / Double(max(1, total)) * 100).rounded(.down)))% · \(Fmt.bytes(copied)) de \(Fmt.bytes(total))"
        case .transfer(let items, let bytes): return "\(Fmt.count(items)) \(items == 1 ? "arquivo" : "arquivos") · \(Fmt.bytes(bytes))"
        case .complete: return "Réplica completa"
        case .unknown: return "Aguardando"
        }
    }

    private func deviceLine(_ snap: StatusSnapshot) -> String {
        guard let d = snap.device else { return "Nenhum dispositivo escolhido" }
        let name = d.volume?.name ?? d.name
        guard d.isConnected, let v = d.volume else { return "\(name) · \(Presentation.connectionLabel(snap))" }
        return "\(name) — \(Fmt.bytes(v.availableCapacity)) livres"
    }

    private func info(_ symbol: String, _ text: String) -> some View {
        Label(text, systemImage: symbol).font(.system(size: 11)).foregroundStyle(MirrorPalette.muted).lineLimit(2)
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
                .background(hover && enabled ? MirrorPalette.hover : .clear, in: RoundedRectangle(cornerRadius: 5))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}
