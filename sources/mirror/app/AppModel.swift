import MirrorPresentation
import SwiftUI
import MirrorCore
import ServiceManagement

enum AppSection: String, CaseIterable, Identifiable {
    case overview, folders, devices, activity, settings
    var id: String { rawValue }
    var title: String {
        switch self {
        case .overview: return "Visão geral"
        case .devices: return "Dispositivo"
        case .folders: return "Pastas"
        case .activity: return "Atividade"
        case .settings: return "Ajustes"
        }
    }
    var symbol: String {
        switch self {
        case .overview: return "rectangle.split.2x1"
        case .devices: return "externaldrive"
        case .folders: return "folder"
        case .activity: return "clock"
        case .settings: return "slider.horizontal.3"
        }
    }
    var glyph: MirrorGlyph.Name {
        switch self {
        case .overview: return .overview
        case .devices: return .drive
        case .folders: return .folder
        case .activity: return .clock
        case .settings: return .settings
        }
    }
    /// Sidebar group, as in the reference: monitoring first, then the system.
    var isSystem: Bool { self == .activity || self == .settings }
}

/// Bridge between the engine (MirrorService) and SwiftUI. Holds the latest immutable snapshot;
/// every command is forwarded to the service. The UI never touches files itself.
@MainActor
@Observable
final class AppModel {
    var snapshot: StatusSnapshot = .empty
    var section: AppSection = .overview
    var mainWindowVisible = true
    @ObservationIgnored var scrollPositions: [AppSection: CGFloat] = [:]
    @ObservationIgnored var activityAnchor: ActivityEntry.ID?
    @ObservationIgnored var activitySelection: ActivityView.Selection?
    @ObservationIgnored var revealFolder: UUID?
    var showDeviceSetup = false
    var choosingDevice = false
    var startupError: String?
    var adoptionRequest: AdoptionRequest?
    /// Sources chosen in the folder picker, waiting for the user to choose where their copies go.
    var addRequest: AddRequest?
    /// Folder whose destination the user is changing.
    var changingDestination: FolderSnapshot?
    var alertMessage: String?
    /// Folder shown in the details column of Pastas.
    var selectedFolderID: UUID?
    /// Measured from successive snapshots while a job runs (presentation only; the engine is not asked for it).
    private(set) var transferRate = TransferRate()
    /// No status from the service for too long: shown instead of a possibly stale "all good".
    var serviceUnresponsive = false
    /// Uptime clock (does not advance while the Mac sleeps, so waking up is not mistaken for a hang).
    private var lastSnapshotAt = ProcessInfo.processInfo.systemUptime
    private var livenessTimer: Timer?
    /// The service publishes at least every 30 s (health tick); silence beyond this means it is stuck.
    static let livenessTimeout: TimeInterval = 180

    struct AddRequest: Identifiable {
        let id = UUID()
        var paths: [String]
        var section: AppSection = .overview
    }

    struct AdoptionRequest: Identifiable {
        var id: String { path }
        var path: String
        var existingName: String
        var itemCount: Int
    }

    let service: MirrorService?
    let preferences: Preferences

    init() {
        let env = MirrorService.Environment.standard
        preferences = env.preferences
        do {
            let s = try MirrorService(environment: env)
            service = s
            s.notifier = Bundle.main.bundleIdentifier != nil ? UserNotifier() : nil
            s.onSnapshot = { [weak self] snap in
                Task { @MainActor in self?.apply(snap) }
            }
            s.onEjectDenied = { [weak self] message in
                Task { @MainActor in
                    guard let self else { return }
                    WindowOpener.openMain()
                    self.alertMessage = message
                }
            }
            s.start()
            livenessTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.checkLiveness() }
            }
        } catch {
            service = nil
            startupError = "Não foi possível abrir o banco de dados local do Mirror: \(error.localizedDescription)"
        }
        applyAppearance()
    }

    #if DEBUG
    var previewActivities: [ActivityEntry] = []
    /// Debug-only: a model that displays a fixed snapshot, used by `--render-screens`.
    init(fixedSnapshot: StatusSnapshot) {
        service = nil
        // Absolute path in the temporary directory: never a file in ~/Library/Preferences (CLAUDE.md, isolation).
        preferences = Preferences(defaults: UserDefaults(suiteName: NSTemporaryDirectory() + "mirror-render-\(getpid())/preferences")!)
        snapshot = fixedSnapshot
    }
    #endif

    /// Whether any window of the app is on screen. Kept true until AppKit says otherwise.
    private(set) var interfaceVisible = true

    /// Latest status received while nothing was on screen (O-1): not handed to SwiftUI, so hidden windows
    /// are not recomputed several times a second. Applied as soon as a window becomes visible.
    private var deferredSnapshot: StatusSnapshot?
    private var lastIconUpdate: TimeInterval = 0
    private var iconUpdateScheduled = false

    func setInterfaceVisible(_ visible: Bool) {
        guard visible != interfaceVisible else { return }
        interfaceVisible = visible
        if visible, !serviceUnresponsive, let d = deferredSnapshot {
            deferredSnapshot = nil
            transferRate.record(job: nil, bytes: 0, at: 0) // the gap while hidden is not a measurement
            snapshot = d
        }
        service?.setInterfaceVisible(visible)
    }

    private func checkLiveness() {
        guard service != nil, ProcessInfo.processInfo.systemUptime - lastSnapshotAt > Self.livenessTimeout, !serviceUnresponsive else { return }
        serviceUnresponsive = true
        deferredSnapshot = nil
        snapshot.overall = .attention
        snapshot.progress = nil
        snapshot.message = "O Mirror não está respondendo. O estado exibido pode estar desatualizado."
        service?.store.tech(.error, "ui", "no status from the service for \(Int(Self.livenessTimeout))s")
    }

    private func apply(_ snap: StatusSnapshot) {
        let first = snapshot == .empty
        lastSnapshotAt = ProcessInfo.processInfo.systemUptime
        // Nothing visible: only a change of the overall status (menu bar icon) reaches the views, at most
        // once every 2 s (under constant changes the status can alternate several times a second).
        if !interfaceVisible, !first, !serviceUnresponsive {
            let now = ProcessInfo.processInfo.systemUptime
            if snap.overall == snapshot.overall || now - lastIconUpdate < 2 {
                deferredSnapshot = snap
                if snap.overall != snapshot.overall, !iconUpdateScheduled {
                    iconUpdateScheduled = true
                    Task { @MainActor [weak self] in
                        try? await Task.sleep(for: .seconds(2))
                        guard let self else { return }
                        self.iconUpdateScheduled = false
                        guard !self.interfaceVisible, !self.serviceUnresponsive, let d = self.deferredSnapshot, d.overall != self.snapshot.overall else { return }
                        self.lastIconUpdate = ProcessInfo.processInfo.systemUptime
                        self.deferredSnapshot = nil
                        self.snapshot = d
                    }
                }
                return
            }
            lastIconUpdate = now
        }
        serviceUnresponsive = false
        deferredSnapshot = nil
        measureRate(snap)
        if snapshot != snap { snapshot = snap }
        // First use stays in the overview; the user chooses when to open setup.
    }

    private func measureRate(_ snap: StatusSnapshot) {
        guard let p = snap.progress, p.phase == .copying || p.phase == .scanning || p.phase == .deleting || p.phase == .finishing else {
            transferRate.record(job: nil, bytes: 0, at: 0)
            return
        }
        transferRate.record(job: p.folderName ?? "", bytes: p.bytesDone + p.bytesInFlight, at: ProcessInfo.processInfo.systemUptime)
    }

    // MARK: Commands

    // Acknowledges a request only. The snapshot remains the authority for completion.
    private(set) var syncRequest = 0
    private(set) var syncTarget: UUID?
    func syncNow(_ id: UUID? = nil) {
        syncTarget = id
        syncRequest &+= 1
        service?.syncNow(id)
    }
    func togglePause() { service?.setPaused(!snapshot.isPaused) }
    func setFolderPaused(_ id: UUID, _ paused: Bool) { service?.setFolderPaused(id, paused) }
    func removeFolder(_ id: UUID) { service?.removeFolder(id) }
    func confirmDeletions(_ id: UUID) { service?.confirmDeletions(id) }
    func keepCopies(_ id: UUID) { service?.keepCopies(id) }
    func confirmSource(_ id: UUID) { service?.confirmSourceReplacement(id) }
    func setExclusions(_ id: UUID, _ patterns: [String]) { service?.setExclusions(id, patterns) }
    func recreateMirror() { service?.recreateMirrorOnDevice() }
    func runAudit() { service?.runIntegrityAudit() }
    func refreshVolumes() { service?.refreshVolumes() }

    func chooseDestination(_ volume: VolumeInfo) {
        guard service != nil, !choosingDevice else { return }
        choosingDevice = true
        service?.chooseDestination(volume) { error in
            Task { @MainActor in
                self.choosingDevice = false
                if let error { self.alertMessage = error } else { self.showDeviceSetup = false }
            }
        }
    }

    func forgetDestination() { service?.forgetDestination() }

    /// Folder picker, then the destination sheet.
    func beginAddFolders() {
        guard snapshot.device?.isConnected == true else {
            section = .overview
            if snapshot.device != nil { showDeviceSetup = true }
            return
        }
        FolderPicker.pick { urls in
            guard !urls.isEmpty else { return }
            if self.snapshot.device != nil {
                if self.snapshot.folders.isEmpty { self.section = .overview }
                self.addRequest = AddRequest(paths: urls.map(\.path), section: self.section)
            } else {
                self.addFolders(urls) // no device to choose a place on: the device's default folder
            }
        }
    }

    func planDestinations(_ paths: [String], _ choice: DestinationChoice, _ done: @escaping @MainActor ([DestinationPlan]) -> Void) {
        service?.planDestinations(paths, choice: choice) { plans in Task { @MainActor in done(plans) } }
    }

    func estimateSources(_ paths: [String], _ done: @escaping @MainActor (SourceEstimate) -> Void) {
        service?.estimateSources(paths) { e in Task { @MainActor in done(e) } }
    }

    func addFolders(_ requests: [FolderRequest]) {
        service?.addFolders(requests) { results in
            Task { @MainActor in self.handle(results) }
        }
    }

    func planDestinationChange(_ id: UUID, _ choice: DestinationChoice, _ done: @escaping @MainActor (DestinationChangePlan?) -> Void) {
        service?.planDestinationChange(id, choice: choice) { plan in Task { @MainActor in done(plan) } }
    }

    func changeDestination(_ id: UUID, _ choice: DestinationChoice, acceptExisting: Bool, reuseCopy: Bool, _ done: @escaping @MainActor (String?) -> Void) {
        service?.changeDestination(id, choice: choice, acceptExisting: acceptExisting, reuseCopy: reuseCopy) { error in
            Task { @MainActor in done(error) }
        }
    }

    func useDestinationAnyway(_ id: UUID) { service?.useDestinationAnyway(id) }

    func setDefaultFolder(_ rel: String?) {
        service?.setDefaultFolder(rel) { error in
            Task { @MainActor in if let error { self.alertMessage = error } }
        }
    }

    func addFolders(_ urls: [URL]) {
        service?.addFolders(urls.map(\.path)) { results in
            Task { @MainActor in self.handle(results) }
        }
    }

    func resolveAdoption(_ req: AdoptionRequest, adopt: Bool) {
        adoptionRequest = nil
        service?.resolveAdoption(path: req.path, adopt: adopt) { r in
            Task { @MainActor in self.handle([r]) }
        }
    }

    private func handle(_ results: [AddFolderResult]) {
        var rejected: [String] = []
        for r in results {
            switch r {
            case .added: break
            case .rejected(let path, let reason): rejected.append("\((path as NSString).lastPathComponent): \(reason)")
            case .needsAdoptionConsent(let path, let name, let count):
                adoptionRequest = AdoptionRequest(path: path, existingName: name, itemCount: count)
            case .needsDestinationConsent(let plan):
                rejected.append("\((plan.sourcePath as NSString).lastPathComponent): a pasta \(plan.displayPath) já tem arquivos.")
            }
        }
        if !rejected.isEmpty { alertMessage = rejected.joined(separator: "\n") }
        if results.contains(where: { if case .added = $0 { return true }; return false }) {
            section = snapshot.device == nil ? .overview : .folders
        }
    }

    // MARK: Preferences

    func applyAppearance() {
        switch preferences.appearance {
        case .system: NSApp?.appearance = nil
        case .light: NSApp?.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp?.appearance = NSAppearance(named: .darkAqua)
        }
    }

    func preferencesChanged() { service?.preferencesChanged() }


    func folderName(_ id: UUID) -> String { snapshot.folders.first { $0.id == id }?.name ?? "" }
}

/// Launch at login through the system's official mechanism.
enum LoginItem {
    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }
    static var requiresApproval: Bool { SMAppService.mainApp.status == .requiresApproval }

    static func set(_ enabled: Bool) -> String? {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            return nil
        } catch {
            return "Não foi possível alterar a abertura automática: \(error.localizedDescription). Instale o Mirror na pasta Aplicativos e tente novamente."
        }
    }
}
