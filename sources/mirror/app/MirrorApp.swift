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
                .frame(minWidth: 760, minHeight: 520)
        }
        .defaultSize(width: 920, height: 640)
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
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        @Bindable var model = model
        Group {
            if let error = model.startupError {
                ContentUnavailableView("Não foi possível iniciar", systemImage: "exclamationmark.triangle", description: Text(error))
            } else {
                NavigationSplitView {
                    List(selection: $model.section) {
                        Section {
                            ForEach(AppSection.allCases.filter { $0 != .settings }) { section in
                                Label(section.title, systemImage: section.symbol)
                                    .badge(badge(for: section)).tag(section)
                            }
                        }
                        Section {
                            Label(AppSection.settings.title, systemImage: AppSection.settings.symbol).tag(AppSection.settings)
                        }
                    }
                    .listStyle(.sidebar)
                    .navigationSplitViewColumnWidth(min: 180, ideal: 200, max: 240)
                    .safeAreaInset(edge: .bottom) { SidebarStatus().padding(12) }
                } detail: {
                    switch model.section {
                    case .overview: OverviewView()
                    case .devices: DevicesView()
                    case .folders: FoldersView()
                    case .activity: ActivityView()
                    case .settings: SettingsView()
                    }
                }
            }
        }
        .sheet(isPresented: $model.showDeviceSetup) { DeviceSetupView() }
        .sheet(item: $model.addRequest) { req in AddFoldersSheet(request: req) }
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

    private func badge(for section: AppSection) -> Int {
        switch section {
        case .folders: return model.snapshot.folders.filter { [.attention, .needsConfirmation, .sourceUnavailable, .awaitingAuthorization].contains($0.status) }.count
        default: return 0
        }
    }
}

private struct SidebarStatus: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let device = model.snapshot.device {
                Label(device.volume?.name ?? device.name, systemImage: "externaldrive").font(.callout.weight(.medium)).lineLimit(1).truncationMode(.middle)
            }
            HStack(spacing: 8) {
                SnapshotStatusSymbol(snapshot: model.snapshot, size: 14)
                Text(Presentation.statusTitle(model.snapshot))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(Presentation.setupStep(model.snapshot) == nil ? 1 : 2)
                Spacer(minLength: 0)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { model.section = .overview }
        .help("Abrir a Visão geral")
    }
}
