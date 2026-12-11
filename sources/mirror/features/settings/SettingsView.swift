import SwiftUI
import MirrorCore

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var launchAtLogin = false
    @State private var loginError: String?
    @State private var notifications = true
    @State private var appearance: Preferences.Appearance = .system
    @State private var interval = 60
    @State private var retention = 90
    @State private var weeklyAudit = true
    @State private var policy = MassDeletionPolicy.default
    @State private var loaded = false

    var body: some View {
        VStack(spacing: 12) {
            WorkspaceHeading(title: "Ajustes")
                .padding(.horizontal, WorkspaceLayout.inset)
                .padding(.top, WorkspaceLayout.top)
            Form {
            Section("Geral") {
                Toggle("Abrir o Mirror ao iniciar a sessão", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, v in
                        guard loaded, model.service != nil, v != LoginItem.isEnabled else { return }
                        loginError = LoginItem.set(v)
                        launchAtLogin = LoginItem.isEnabled
                    }
                if model.service != nil && LoginItem.requiresApproval {
                    Text("Aprove o Mirror em Ajustes do Sistema › Geral › Itens de Início.").font(.caption).foregroundStyle(.orange)
                }
                if let loginError { Text(loginError).font(.caption).foregroundStyle(.red) }
                Toggle("Notificar quando houver algo a resolver", isOn: $notifications)
                    .onChange(of: notifications) { _, v in model.preferences.notificationsEnabled = v }
                Picker("Aparência", selection: $appearance) {
                    Text("Automática").tag(Preferences.Appearance.system)
                    Text("Clara").tag(Preferences.Appearance.light)
                    Text("Escura").tag(Preferences.Appearance.dark)
                }
                .onChange(of: appearance) { _, v in model.preferences.appearance = v; model.applyAppearance() }
            }

            Section("Segurança das cópias") {
                Toggle("Confirmar exclusões em grande quantidade", isOn: $policy.enabled)
                DisclosureGroup("Limites de confirmação") {
                    Stepper("Mais de \(Fmt.count(policy.maxFiles)) arquivos", value: $policy.maxFiles, in: 100...100_000, step: 100)
                        .disabled(!policy.enabled)
                    Picker("Ou mais de", selection: $policy.maxFraction) {
                        Text("25% da pasta").tag(0.25)
                        Text("50% da pasta").tag(0.5)
                        Text("75% da pasta").tag(0.75)
                    }.disabled(!policy.enabled)
                    Text("Exclusões normais são aplicadas automaticamente. Quantidades fora do comum pedem sua confirmação.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }.onChange(of: policy) { _, value in if loaded { model.service?.setMassDeletionPolicy(value) } }

            Section("Integridade") {
                Toggle("Conferir as cópias semanalmente", isOn: $weeklyAudit)
                    .onChange(of: weeklyAudit) { _, value in model.preferences.weeklyAudit = value }
                HStack {
                    Text(model.snapshot.lastAudit.map { "Última conferência: \(Fmt.relative($0).lowercased())" } ?? "Nenhuma conferência realizada")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button(model.snapshot.auditRunning ? "Conferindo…" : "Conferir agora") { model.runAudit() }
                        .disabled(model.snapshot.auditRunning || model.snapshot.device?.isConnected != true)
                }
            }
            Section {
                DisclosureGroup("Ajustes avançados") {
                    Picker("Revisar todas as pastas", selection: $interval) {
                        ForEach(Preferences.reconcileChoices, id: \.self) { minutes in Text(intervalLabel(minutes)).tag(minutes) }
                    }.onChange(of: interval) { _, value in model.preferences.reconcileIntervalMinutes = value; model.preferencesChanged() }
                    Picker("Manter histórico", selection: $retention) {
                        ForEach(Preferences.retentionChoices, id: \.self) { days in Text("\(days) dias").tag(days) }
                    }.onChange(of: retention) { _, value in model.preferences.activityRetentionDays = value }
                    Text("As alterações já são detectadas automaticamente. A revisão periódica é uma conferência adicional.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                DisclosureGroup("Sobre o Mirror") {
                    LabeledContent("Versão", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "desenvolvimento")
                }
            }
        }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .frame(maxWidth: WorkspaceLayout.width, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onAppear {
            let p = model.preferences
            notifications = p.notificationsEnabled
            appearance = p.appearance
            interval = p.reconcileIntervalMinutes
            retention = p.activityRetentionDays
            weeklyAudit = p.weeklyAudit
            launchAtLogin = model.service != nil && LoginItem.isEnabled
            policy = model.service?.massDeletionPolicy() ?? .default
            DispatchQueue.main.async { loaded = true }
        }
    }

    private func intervalLabel(_ m: Int) -> String {
        switch m {
        case ..<60: return "A cada \(m) minutos"
        case 60: return "A cada hora"
        case 1440: return "Uma vez por dia"
        default: return "A cada \(m / 60) horas"
        }
    }
}
