import MirrorPresentation
import SwiftUI
import MirrorCore

// MARK: - Central panel

struct HeroPanel: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppModel.self) private var model

    var body: some View {
        let snap = model.snapshot
        let meter = Presentation.meter(snap)
        let active = (snap.overall.isActive || snap.progress != nil) && !snap.isPaused
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 10) {
                        StatusDot(kind: snap.overall.dot, size: 9)
                        Text(Presentation.heroTitle(snap))
                            .font(.system(size: 25, weight: .semibold)).tracking(-0.8)
                            .contentTransition(.opacity)
                            .accessibilityAddTraits(.isHeader)
                    }
                    Text(Presentation.heroSubtitle(snap))
                        .font(MirrorType.body).foregroundStyle(MirrorPalette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                if let action = Presentation.primaryAction(snap) { actionButton(action) }
            }
            .padding(.top, 4)

            ViewThatFits(in: .horizontal) {
                flow(snap, meter: meter, active: active, endWidth: 106, gap: 24)
                flow(snap, meter: meter, active: active, endWidth: 90, gap: 12)
            }
            .padding(.top, 25).padding(.bottom, 23)

            metrics(snap, meter: meter, active: active)
        }
        .animation(Motion.connection, value: snap.overall)
        .animation(Motion.connection, value: snap.isPaused)
    }

    @ViewBuilder private func actionButton(_ action: Presentation.PrimaryAction) -> some View {
        switch action {
        case .pause:
            Button { model.togglePause() } label: { Label { Text("Pausar sincronização") } icon: { MirrorGlyph(.pause, size: IconSize.inline) } }
                .buttonStyle(MirrorButtonStyle())
        case .resume:
            Button { model.togglePause() } label: { Label { Text("Retomar sincronização") } icon: { MirrorGlyph(.play, size: IconSize.inline) } }
                .buttonStyle(MirrorButtonStyle(kind: .primary))
        case .syncNow:
            Button { model.syncNow() } label: { Label { Text("Sincronizar agora") } icon: { SyncRequestIcon(size: IconSize.inline) } }
                .buttonStyle(MirrorButtonStyle())
                .keyboardShortcut("r", modifiers: .command)
        case .showDevice:
            Button { model.section = .devices } label: { Label { Text("Ver dispositivo") } icon: { MirrorGlyph(.drive, size: IconSize.inline) } }
                .buttonStyle(MirrorButtonStyle())
        }
    }

    private func flow(_ snap: StatusSnapshot, meter: Presentation.Meter, active: Bool, endWidth: CGFloat, gap: CGFloat) -> some View {
        let connected = snap.device?.isConnected == true
        let compact = endWidth < 100
        return HStack(alignment: .center, spacing: gap) {
            FlowEnd(glyph: .mac, glyphSize: compact ? 46 : 64, title: "Este Mac", caption: "Origem")
                .frame(width: endWidth)
            MeterView(meter: meter, active: active, snapshot: snap, compact: compact)
                // ViewThatFits must measure the available track, independent of the current file.
                .frame(minWidth: 230, idealWidth: 300, maxWidth: .infinity)
            FlowEnd(glyph: .drive, glyphSize: compact ? 44 : 58, title: snap.device.map { $0.volume?.name ?? $0.name } ?? "Dispositivo",
                    caption: snap.device == nil ? "A escolher" : connected ? "Destino" : snap.deviceEjected ? "Ejetado" : "Desconectado")
                .frame(width: endWidth)
                .opacity(connected ? 1 : 0.45)
                .animation(Motion.connection, value: connected)
        }
    }

    private func metrics(_ snap: StatusSnapshot, meter: Presentation.Meter, active: Bool) -> some View {
        let rate = model.transferRate.bytesPerSecond
        let pairs: [(String, String)]
        if active || snap.progress != nil {
            let speed = ("Velocidade", rate.map { Fmt.bytes(Int64($0)) + "/s" } ?? "Medindo…")
            if meter.fraction == nil {
                // A sync of changes has no known total: the current file's progress is what can be measured.
                let item = snap.progress?.currentItemFraction.map { "\(Int(($0 * 100).rounded(.down)))%" } ?? "—"
                pairs = [speed, ("Arquivo atual", item)]
            } else {
                pairs = [speed, ("Tempo restante", Presentation.secondsRemaining(snap, bytesPerSecond: rate).map(Presentation.durationText) ?? "Calculando…")]
            }
        } else {
            pairs = [("Última sincronização", snap.lastSuccessfulSync.map { Fmt.relative($0) } ?? "Ainda não concluída"),
                     ("Alterações na fila", snap.pendingOperations == 0 ? "Nenhuma" : Fmt.count(snap.pendingOperations))]
        }
        return VStack(spacing: 0) {
            Hairline()
            HStack(alignment: .top, spacing: 0) {
                ForEach(Array(pairs.enumerated()), id: \.offset) { index, pair in
                    HStack(spacing: 0) {
                        if index > 0 { Hairline(vertical: true).padding(.trailing, 24) }
                        VStack(alignment: .leading, spacing: WorkspaceLayout.labelSpacing) {
                            Text(pair.0).font(MirrorType.caption).foregroundStyle(MirrorPalette.muted)
                            Text(pair.1).font(.system(size: 18, weight: .medium)).tracking(-0.5).monospacedDigit()
                                .lineLimit(1).minimumScaleFactor(0.7)
                                .contentTransition(reduceMotion ? .identity : .numericText())
                                .animation(reduceMotion ? nil : Motion.counter, value: pair.1)
                        }
                        .id(pair.0)
                        .transition(.asymmetric(
                            insertion: .opacity.animation(.easeOut(duration: 0.22).delay(meter.isComplete ? 0.26 : 0.14)),
                            removal: .opacity.animation(.easeIn(duration: 0.13))))
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 15).padding(.bottom, 17)
            Hairline()
        }
        .animation(Motion.page, value: active)
        .accessibilityElement(children: .combine)
    }
}

private struct FlowEnd: View {
    var glyph: MirrorGlyph.Name
    var glyphSize: CGFloat
    var title: String
    var caption: String

    var body: some View {
        VStack(spacing: 0) {
            MirrorGlyph(glyph, size: glyphSize, lineWidth: 1.05)
                .frame(height: 65)
            Text(title).font(MirrorType.label).lineLimit(1).truncationMode(.middle)
                .minimumScaleFactor(0.85).help(title)
                .padding(.top, 8)
            Text(caption).font(.system(size: 10)).foregroundStyle(MirrorPalette.muted).padding(.top, 2)
        }
        .multilineTextAlignment(.center)
        .accessibilityElement(children: .combine)
    }
}

/// Large figure, metal bar and the two labels under it.
private struct MeterView: View {
    var meter: Presentation.Meter
    var active: Bool
    var snapshot: StatusSnapshot
    var compact: Bool
    @State private var lastChange: TimeInterval?
    @State private var duration = 0.3
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let parts = content
        VStack(spacing: 0) {
            if meter == .unknown {
                HStack(spacing: 10) {
                    Hairline()
                    MirrorGlyph(.arrow, size: 17)
                    Hairline()
                }
                .foregroundStyle(MirrorPalette.muted)
            } else {
                figure(parts.value, unit: parts.unit, number: parts.number)
                HStack(spacing: 5) {
                    MetalProgressBar(fraction: meter.fraction, height: 7, active: active)
                    ZStack {
                        if meter.isComplete {
                            MirrorGlyph(.check, size: 15).foregroundStyle(MirrorPalette.success)
                                .transition(.opacity.combined(with: .scale(scale: 0.78)))
                        } else {
                            MirrorGlyph(.arrow, size: 15).foregroundStyle(MirrorPalette.muted)
                        }
                    }
                    .frame(width: 15, height: 15)
                    .animation(meter.isComplete ? Motion.page.delay(0.28) : Motion.hover, value: meter.isComplete)
                }
            }
            captions(parts.leading, parts.trailing)
        }
        .frame(minHeight: compact ? 98 : 108)
        .padding(.bottom, 8)
        .animation(Motion.connection, value: meter == .unknown)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Do Mac para o dispositivo")
        .accessibilityValue(meter == .unknown ? Presentation.heroTitle(snapshot) : "\(parts.value) \(parts.unit). \(parts.leading). \(parts.trailing)")
    }

    private func figure(_ value: String, unit: String, number: Double) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(value)
                .font(.system(size: compact ? 38 : 46, weight: .regular)).tracking(-2.7)
                .monospacedDigit()
                .contentTransition(reduceMotion ? .identity : .numericText(value: number))
            if !unit.isEmpty {
                Text(unit).font(.system(size: unit == "%" ? 24 : 18)).tracking(-0.7)
                    .foregroundStyle(MirrorPalette.muted)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .animation(reduceMotion ? nil : .easeOut(duration: meter.isComplete ? 0.42 : duration), value: number)
        .onChange(of: number) { _, _ in
            let now = ProcessInfo.processInfo.systemUptime
            if let lastChange { duration = Presentation.counterDuration(interval: now - lastChange) }
            lastChange = now
        }
        .padding(.bottom, 14)
    }

    @ViewBuilder private func captions(_ leading: String, _ trailing: String) -> some View {
        if !leading.isEmpty || !trailing.isEmpty {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(leading)
                    .contentTransition(reduceMotion ? .identity : .numericText())
                    .animation(reduceMotion ? nil : Motion.counter, value: leading)
                    .layoutPriority(1)
                FileCaption(text: trailing)
                    .truncationMode(.middle)
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .trailing)
                    .id(meter.isComplete)
            }
            .lineLimit(1)
            .font(.system(size: 11).monospacedDigit())
            .foregroundStyle(MirrorPalette.muted)
            .padding(.top, 9)
        }
    }

    private var content: (number: Double, value: String, unit: String, leading: String, trailing: String) {
        let p = snapshot.progress
        let item = p?.currentItem.map { ($0 as NSString).lastPathComponent }
        switch meter {
        case .firstCopy(let copied, let total):
            let pct = Int((Double(copied) / Double(max(1, total)) * 100).rounded(.down))
            return (Double(pct), "\(pct)", "%", "\(Fmt.bytes(copied)) / \(Fmt.bytes(total))", item ?? p?.folderName ?? "Primeira cópia")
        case .transfer(let items, let bytes):
            return (Double(items), Fmt.count(items), items == 1 ? "arquivo" : "arquivos", "\(Fmt.bytes(bytes)) nesta etapa",
                    item ?? phase(p) ?? "")
        case .complete(let files):
            let managed = snapshot.device?.storage?.managedEstimate
            return (100, "100", "%", files == 1 ? "1 arquivo espelhado" : "\(Fmt.count(files)) arquivos espelhados", managed.map { "≈ \(Fmt.bytes($0)) no dispositivo" } ?? "")
        case .unknown:
            return (0, "", "", "", "")
        }
    }

    private func phase(_ p: ProgressSnapshot?) -> String? {
        guard let p else { return nil }
        let folder = p.folderName.map { " · \($0)" } ?? ""
        switch p.phase {
        case .scanning: return "Verificando" + folder
        case .copying: return "Copiando" + folder
        case .deleting: return "Atualizando o espelho" + folder
        case .finishing: return "Concluindo" + folder
        case .auditing: return "Conferindo a integridade" + folder
        case .idle: return "Preparando" + folder
        }
    }
}

/// Coalesce rapid changes without starving the last name in a burst.
private struct FileCaption: View {
    let text: String
    @State private var displayed: String?
    @State private var nextUpdate = ContinuousClock.now
    @Environment(\.motionPaused) private var paused

    var body: some View {
        Text(displayed ?? text)
            .contentTransition(.opacity)
            .animation(paused ? nil : .easeOut(duration: 0.14), value: displayed)
            .help(displayed ?? text)
            .task(id: text) {
                if !paused && nextUpdate > .now {
                    do { try await Task.sleep(until: nextUpdate, clock: .continuous) }
                    catch { return }
                }
                guard !Task.isCancelled else { return }
                displayed = text
                nextUpdate = .now + .milliseconds(210)
            }
    }
}
