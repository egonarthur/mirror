import MirrorPresentation
import SwiftUI
import MirrorCore

@main
struct MirrorApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model: AppModel

    init() {
        #if DEBUG
        ScreenRenderer.runIfRequested()
        #endif
        let m = AppModel()
        AppDelegate.sharedModel = m
        _model = State(initialValue: m)
    }

    var body: some Scene {
        Window("Mirror", id: "main") {
            RootView()
                .environment(model)
                .frame(minWidth: 860, minHeight: 560)
        }
        .defaultSize(width: 1180, height: 780)
        .windowToolbarStyle(.unified(showsTitle: false))
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(after: .appInfo) {
                Button("Sincronizar agora") { model.syncNow() }
                    .disabled(!Presentation.canSync(model.snapshot))
                    .keyboardShortcut("r", modifiers: [.command])
            }
        }

        MenuBarExtra {
            MenuBarView()
                .environment(model)
        } label: {
            Image(systemName: Presentation.menuBarSymbol(model.snapshot))
                .accessibilityLabel("Mirror: \(Presentation.statusTitle(model.snapshot))")
        }
        .menuBarExtraStyle(.window)
    }
}

struct RootView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var motionPaused: Bool {
        #if DEBUG
        if CommandLine.arguments.contains("--reduce-motion") { return true }
        #endif
        return reduceMotion || !model.mainWindowVisible
    }

    var destinationPreview: SheetPreview? = nil
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    /// Identity of the page on screen: changing it plays the page transition.
    private var pageKey: String {
        if let request = model.addRequest, model.section == request.section { return "add-" + request.id.uuidString }
        return model.section.rawValue
    }

    var body: some View {
        @Bindable var model = model
        Group {
            if let error = model.startupError {
                ContentUnavailableView("Não foi possível iniciar", systemImage: "exclamationmark.triangle", description: Text(error))
            } else {
                VStack(spacing: 0) {
                    Hairline()
                    HStack(spacing: 0) {
                        Sidebar()
                            .frame(width: WorkspaceLayout.sidebar)
                        Hairline(vertical: true)
                        ZStack {
                            ZStack(alignment: .top) {
                                if let request = model.addRequest, model.section == request.section {
                                    AddFoldersDestinationView(request: request, preview: destinationPreview)
                                } else {
                                    switch model.section {
                                    case .overview: OverviewView()
                                    case .devices: DevicesView()
                                    case .folders: FoldersView()
                                    case .activity: ActivityView()
                                    case .settings: SettingsView()
                                    }
                                }
                            }
                            .id(pageKey)
                            .transition(motionPaused ? .identity : Motion.pageTransition)
                        }
                        .animation(motionPaused ? nil : Motion.navigation, value: pageKey)
                        .clipped()
                        .frame(maxWidth: WorkspaceLayout.width, maxHeight: .infinity, alignment: .top)
                        .overlay(alignment: .leading) { Hairline(vertical: true) }
                        .overlay(alignment: .trailing) { Hairline(vertical: true) }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(MirrorPalette.canvas)
                    }
                }
                .tint(MirrorPalette.accent)
                .accentColor(MirrorPalette.accent)
                .foregroundStyle(MirrorPalette.text)
                .toolbarBackground(MirrorPalette.sidebar, for: .windowToolbar)
                .toolbarBackground(.visible, for: .windowToolbar)
            }
        }
        .environment(\.motionPaused, motionPaused)
        .transaction { transaction in
            if motionPaused {
                transaction.animation = nil
                transaction.disablesAnimations = true
            }
        }
        .sheet(isPresented: $model.showDeviceSetup) { DeviceSetupView() }
        .onChange(of: model.section) { _, section in
            if let request = model.addRequest, request.section != section { model.addRequest = nil }
        }
        .sheet(item: $model.changingDestination) { folder in ChangeDestinationSheet(folder: folder) }
        .alert("Atenção", isPresented: Binding(get: { model.alertMessage != nil }, set: { if !$0 { model.alertMessage = nil } })) {
            Button("OK") { model.alertMessage = nil }
        } message: { Text(model.alertMessage ?? "") }
        .alert(item: $model.adoptionRequest) { req in
            Alert(title: Text("Já existe uma cópia desta pasta no dispositivo"),
                  message: Text("\"\(req.existingName)\" contém \(req.itemCount) item(ns) de um espelhamento anterior da mesma pasta.\n\nReutilizar a cópia evita copiar tudo de novo; itens que não existem mais no Mac serão removidos dela."),
                  primaryButton: .default(Text("Reutilizar cópia")) { model.resolveAdoption(req, adopt: true) },
                  secondaryButton: .cancel(Text("Criar cópia separada")) { model.resolveAdoption(req, adopt: false) })
        }
        .onAppear { WindowOpener.open = { openWindow(id: "main") } }
    }

}

/// Resolve both highlights in the sidebar's coordinates, behind every row and group title.
private struct SidebarBounds: PreferenceKey {
    static let defaultValue: [AppSection: Anchor<CGRect>] = [:]
    static func reduce(value: inout [AppSection: Anchor<CGRect>], nextValue: () -> [AppSection: Anchor<CGRect>]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

private struct Sidebar: View {
    @Environment(AppModel.self) private var model
    @State private var hovered: AppSection?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            group("Monitoramento", AppSection.allCases.filter { !$0.isSystem })
            group("Sistema", AppSection.allCases.filter(\.isSystem))
            Spacer(minLength: 12)
            SidebarDevice()
        }
        .backgroundPreferenceValue(SidebarBounds.self) { bounds in
            GeometryReader { geometry in
                if let hovered, hovered != model.section, let anchor = bounds[hovered] {
                    let frame = geometry[anchor]
                    RoundedRectangle(cornerRadius: 5).fill(MirrorPalette.hover.opacity(0.8))
                        .frame(width: frame.width, height: frame.height)
                        .position(x: frame.midX, y: frame.midY)
                }
                if let anchor = bounds[model.section] {
                    let frame = geometry[anchor]
                    RoundedRectangle(cornerRadius: 5).fill(MirrorPalette.active)
                        .overlay(alignment: .leading) { Rectangle().fill(MirrorPalette.text).frame(width: 2) }
                        .clipShape(RoundedRectangle(cornerRadius: 5))
                        .frame(width: frame.width, height: frame.height)
                        .position(x: frame.midX, y: frame.midY)
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .animation(Motion.navigation, value: model.section)
        .animation(Motion.hover, value: hovered)
        .padding(.horizontal, 10)
        .padding(.top, 14)
        .padding(.bottom, 12)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(MirrorPalette.sidebar)
    }

    private func group(_ title: String, _ sections: [AppSection]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title.uppercased())
                .font(.system(size: 10)).tracking(0.6)
                .foregroundStyle(MirrorPalette.dim)
                .padding(.horizontal, 9).padding(.top, 8).padding(.bottom, 2)
            ForEach(sections) { section in
                SidebarItem(section: section, badge: badge(for: section), hover: hovered == section)
                    .anchorPreference(key: SidebarBounds.self, value: .bounds) { [section: $0] }
                    .onHover { inside in
                        if inside { hovered = section }
                        else if hovered == section { hovered = nil }
                    }
            }
        }
        .padding(.bottom, 10)
    }

    private func badge(for section: AppSection) -> Int {
        switch section {
        case .folders: return model.snapshot.folders.filter(\.status.needsUser).count
        default: return 0
        }
    }
}

private struct SidebarItem: View {
    @Environment(AppModel.self) private var model
    var section: AppSection
    var badge: Int
    var hover: Bool

    var body: some View {
        let current = model.section == section
        Button { if !current { model.section = section } } label: {
            HStack(spacing: 9) {
                MirrorGlyph(section.glyph, size: IconSize.row)
                    .scaleEffect(current ? 1 : 0.94)
                Text(section.title).font(MirrorType.body)
                Spacer(minLength: 4)
                if badge > 0 {
                    Text("\(badge)").font(.system(size: 10, weight: .semibold)).monospacedDigit()
                        .contentTransition(.numericText(value: Double(badge)))
                        .foregroundStyle(MirrorPalette.inverse)
                        .padding(.horizontal, 5).frame(minWidth: 16, minHeight: 16)
                        .background(MirrorPalette.warning, in: Capsule())
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .foregroundStyle(current || hover ? MirrorPalette.text : MirrorPalette.muted)
            .padding(.horizontal, 10).padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(Motion.hover, value: badge)
        .accessibilityAddTraits(current ? .isSelected : [])
        .accessibilityValue(badge > 0 ? "\(badge) precisam de atenção" : "")
    }
}

/// Device and its free space at the foot of the sidebar; opens the device page.
private struct SidebarDevice: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let snap = model.snapshot
        VStack(alignment: .leading, spacing: 0) {
            Hairline().padding(.horizontal, -2)
            Button { model.section = snap.device == nil ? .overview : .devices } label: {
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 8) {
                        MirrorGlyph(.drive, size: 18).foregroundStyle(MirrorPalette.muted)
                            .opacity(snap.device?.isConnected == true ? 1 : 0.55)
                        Text(snap.device.map { $0.volume?.name ?? $0.name } ?? "Nenhum dispositivo")
                            .font(.system(size: 12)).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 4)
                        StatusDot(kind: snap.device?.isConnected == true ? (snap.device?.problem == nil ? .success : .attention) : .outlined)
                    }
                    Text(capacity(snap))
                        .lineLimit(1).minimumScaleFactor(0.9)
                        .contentTransition(.opacity)
                        .animation(Motion.page, value: capacity(snap))
                        .font(.system(size: 10)).foregroundStyle(MirrorPalette.muted).monospacedDigit()
                        .padding(.leading, 26)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.vertical, 6).padding(.horizontal, 6)
            .hoverHighlight()
            .clipShape(RoundedRectangle(cornerRadius: 5))
            .padding(.horizontal, -6)
            .padding(.top, 6)
            .animation(Motion.connection, value: snap.device?.isConnected)
            .help(snap.device == nil ? "Escolher o dispositivo" : "Abrir o dispositivo")
            GeometryReader { geometry in
                if let device = snap.device, device.isConnected, let volume = device.volume, volume.totalCapacity > 0 {
                    let used = 1 - Double(volume.availableCapacity) / Double(volume.totalCapacity)
                    Capsule().fill(MirrorPalette.track)
                        .overlay(alignment: .leading) {
                            Capsule().fill(MirrorPalette.muted.opacity(0.65))
                                .frame(width: geometry.size.width * min(1, max(0, used)))
                                .animation(Motion.connection, value: volume.availableCapacity)
                        }
                        .transition(.opacity)
                }
            }
            .frame(height: 2)
            .animation(Motion.connection, value: snap.device?.isConnected)
            .accessibilityHidden(true)
            HStack {
                Text("Local · Offline")
                Spacer()
                Text((Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String).map { "Versão \($0)" } ?? "")
            }
            .font(.system(size: 10)).foregroundStyle(MirrorPalette.dim)
            .padding(.top, 10)
        }
        .padding(.horizontal, 8)
    }

    private func capacity(_ snap: StatusSnapshot) -> String {
        guard let device = snap.device else { return "Escolha onde guardar as cópias" }
        if device.problem != nil { return "Verificação necessária" }
        guard device.isConnected, let volume = device.volume else {
            return snap.deviceEjected ? "Ejetado · aguardando conexão" : "Aguardando conexão"
        }
        return "\(Fmt.bytes(volume.availableCapacity)) disponíveis"
    }
}
