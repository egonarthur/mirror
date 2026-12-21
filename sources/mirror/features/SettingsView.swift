import SwiftUI
import MirrorPresentation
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
        PageScroll(section: .settings) {
            VStack(alignment: .leading, spacing: WorkspaceLayout.gap) {
                PageHeader(title: "Ajustes", subtitle: "Preferências deste Mac. Nada sai do computador.")
                    .padding(.horizontal, -WorkspaceLayout.inset).padding(.bottom, -WorkspaceLayout.gap + 4)
                Card(title: "Geral") {
                row("Abrir o Mirror ao iniciar a sessão", "Monitorar alterações automaticamente, só na barra de menus") {
                    Toggle("Abrir o Mirror ao iniciar a sessão", isOn: $launchAtLogin)
                        .modifier(SettingFeedback(value: launchAtLogin, ready: loaded) {
                            model.service != nil && loginError == nil && !LoginItem.requiresApproval && LoginItem.isEnabled == launchAtLogin
                        })
                        .onChange(of: launchAtLogin) { _, v in
                            guard loaded, model.service != nil, v != LoginItem.isEnabled else { return }
                            loginError = LoginItem.set(v)
                            launchAtLogin = LoginItem.isEnabled
                        }
                }
                if model.service != nil && LoginItem.requiresApproval {
                    note("Aprove o Mirror em Ajustes do Sistema › Geral › Itens de Início.")
                }
                if let loginError { note(loginError) }
                CardDivider()
                row("Notificações", "Avisar quando houver algo a resolver") {
                    Toggle("Notificações", isOn: $notifications)
                        .modifier(SettingFeedback(value: notifications, ready: loaded) { model.preferences.notificationsEnabled == notifications })
                        .onChange(of: notifications) { _, v in model.preferences.notificationsEnabled = v }
                }
                CardDivider()
                row("Tema da interface", "Automático segue a aparência do Mac") {
                    Picker("Tema da interface", selection: $appearance) {
                        Text("Automático").tag(Preferences.Appearance.system)
                        Text("Claro").tag(Preferences.Appearance.light)
                        Text("Escuro").tag(Preferences.Appearance.dark)
                    }
                    .pickerStyle(.segmented).fixedSize()
                    .modifier(SettingFeedback(value: appearance, ready: loaded) { model.preferences.appearance == appearance })
                    .onChange(of: appearance) { _, v in
                        guard model.preferences.appearance != v else { return }
                        model.preferences.appearance = v; model.applyAppearance()
                    }
                }

                }
                Card(title: "Segurança das cópias") {
                row("Confirmar exclusões em grande quantidade", "Exclusões normais são aplicadas automaticamente. Quantidades fora do comum pedem sua confirmação.") {
                    Toggle("Confirmar exclusões em grande quantidade", isOn: $policy.enabled)
                        .modifier(SettingFeedback(value: policy.enabled, ready: loaded) { model.service?.massDeletionPolicy() == policy })
                }
                CardDivider()
                row("Limite em arquivos", "Pedir confirmação acima de \(Fmt.count(policy.maxFiles)) arquivos") {
                    Stepper("Limite em arquivos", value: $policy.maxFiles, in: 100...100_000, step: 100).labelsHidden()
                        .modifier(SettingFeedback(value: policy.maxFiles, ready: loaded) { model.service?.massDeletionPolicy() == policy })
                }
                .disabled(!policy.enabled).opacity(policy.enabled ? 1 : 0.5)
                CardDivider()
                row("Limite proporcional", "Ou quando a exclusão atingir esta parte da pasta") {
                    Picker("Limite proporcional", selection: $policy.maxFraction) {
                        Text("25%").tag(0.25)
                        Text("50%").tag(0.5)
                        Text("75%").tag(0.75)
                    }.pickerStyle(.segmented).fixedSize()
                    .modifier(SettingFeedback(value: policy.maxFraction, ready: loaded) { model.service?.massDeletionPolicy() == policy })
                }
                .disabled(!policy.enabled).opacity(policy.enabled ? 1 : 0.5)

                }
                Card(title: "Integridade") {
                row("Conferir as cópias semanalmente", "Compara o conteúdo do espelho com a origem") {
                    Toggle("Conferir as cópias semanalmente", isOn: $weeklyAudit)
                        .modifier(SettingFeedback(value: weeklyAudit, ready: loaded) { model.preferences.weeklyAudit == weeklyAudit })
                        .onChange(of: weeklyAudit) { _, value in model.preferences.weeklyAudit = value }
                }
                CardDivider()
                row("Conferência manual", model.snapshot.lastAudit.map { "Última conferência \(Fmt.relative($0).lowercased())" } ?? "Nenhuma conferência realizada") {
                    Button(model.snapshot.auditRunning ? "Conferindo…" : "Conferir agora") { model.runAudit() }
                        .buttonStyle(MirrorButtonStyle())
                        .disabled(model.snapshot.auditRunning || model.snapshot.device?.isConnected != true)
                }

                }
                Card(title: "Avançado") {
                row("Revisar todas as pastas", "As alterações já são detectadas na hora. A revisão periódica é uma conferência adicional.") {
                    Picker("Revisar todas as pastas", selection: $interval) {
                        ForEach(Preferences.reconcileChoices, id: \.self) { minutes in Text(intervalLabel(minutes)).tag(minutes) }
                    }.fixedSize()
                    .modifier(SettingFeedback(value: interval, ready: loaded) { model.preferences.reconcileIntervalMinutes == interval })
                    .onChange(of: interval) { _, value in model.preferences.reconcileIntervalMinutes = value; model.preferencesChanged() }
                }
                CardDivider()
                row("Manter histórico", "Registros de atividade mais antigos são apagados deste Mac") {
                    Picker("Manter histórico", selection: $retention) {
                        ForEach(Preferences.retentionChoices, id: \.self) { days in Text("\(days) dias").tag(days) }
                    }.fixedSize()
                    .modifier(SettingFeedback(value: retention, ready: loaded) { model.preferences.activityRetentionDays == retention })
                    .onChange(of: retention) { _, value in model.preferences.activityRetentionDays = value }
                }

                }
                Card(title: "Sobre") {
                HStack(spacing: 14) {
                    MirrorLogo(height: 18)
                    Spacer()
                    Text("Versão \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "de desenvolvimento")")
                        .font(.system(size: 11, design: .monospaced)).foregroundStyle(MirrorPalette.muted)
                }
                .padding(.horizontal, WorkspaceLayout.rowInset).padding(.vertical, 16)
                }
            }
            .padding(.horizontal, WorkspaceLayout.inset)
            .padding(.bottom, WorkspaceLayout.inset)
            .labelsHidden()
            .toggleStyle(MirrorToggleStyle())
        }
        .animation(Motion.hover, value: policy.enabled)
        .onChange(of: policy) { _, value in if loaded { model.service?.setMassDeletionPolicy(value) } }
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

    private func row<Control: View>(_ title: String, _ detail: String, @ViewBuilder control: () -> Control) -> some View {
        CardRow(title: title, detail: detail, control: control)
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 11, weight: .semibold)).foregroundStyle(MirrorPalette.warning).padding(.horizontal, WorkspaceLayout.rowInset).padding(.bottom, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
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

/// The mark occupies the existing gap next to the control. Never acknowledge an unconfirmed change.
private struct SettingFeedback<Value: Equatable>: ViewModifier {
    var value: Value
    var ready: Bool
    var accepted: () -> Bool
    @State private var change = 0
    @State private var confirmed = false

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .leading) {
                if confirmed {
                    MirrorGlyph(.check, size: 12).foregroundStyle(MirrorPalette.success)
                        .offset(x: -15).allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .animation(Motion.hover, value: confirmed)
            .onChange(of: value) { _, _ in
                if ready { confirmed = false; change += 1 }
            }
            .task(id: change) {
                guard change > 0 else { return }
                do {
                    try await Task.sleep(for: .milliseconds(240))
                    guard accepted() else { return }
                    confirmed = true
                    try await Task.sleep(for: .milliseconds(900))
                    confirmed = false
                } catch { return }
            }
    }
}
