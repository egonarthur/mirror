import SwiftUI
import MirrorCore

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var launchAtLogin = LoginItem.isEnabled
    @State private var loginError: String?
    @State private var notifications = true
    @State private var appearance: Preferences.Appearance = .system
    @State private var interval = 60
    @State private var retention = 90
    @State private var weeklyAudit = true
    @State private var policy = MassDeletionPolicy.default
    @State private var confirmForget = false
    @State private var loaded = false

    var body: some View {
        Form {
            Section("Geral") {
                Toggle("Abrir o Mirror ao iniciar a sessão", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, v in
                        guard loaded, v != LoginItem.isEnabled else { return }
                        loginError = LoginItem.set(v)
                        launchAtLogin = LoginItem.isEnabled
                    }
                if LoginItem.requiresApproval {
                    Text("Aprove o Mirror em Ajustes do Sistema › Geral › Itens de Início.").font(.caption).foregroundStyle(.orange)
                }
                if let loginError { Text(loginError).font(.caption).foregroundStyle(.red) }
                Toggle("Notificar quando algo precisar da minha atenção", isOn: $notifications)
                    .onChange(of: notifications) { _, v in model.preferences.notificationsEnabled = v }
                Picker("Aparência", selection: $appearance) {
                    Text("Automática").tag(Preferences.Appearance.system)
                    Text("Clara").tag(Preferences.Appearance.light)
                    Text("Escura").tag(Preferences.Appearance.dark)
                }
                .onChange(of: appearance) { _, v in model.preferences.appearance = v; model.applyAppearance() }
            }

            Section {
                Picker("Verificação complementar", selection: $interval) {
                    ForEach(Preferences.reconcileChoices, id: \.self) { m in Text(intervalLabel(m)).tag(m) }
                }
                .onChange(of: interval) { _, v in model.preferences.reconcileIntervalMinutes = v; model.preferencesChanged() }
                Toggle("Verificar a integridade do conteúdo semanalmente", isOn: $weeklyAudit)
                    .onChange(of: weeklyAudit) { _, v in model.preferences.weeklyAudit = v }
                HStack {
                    Text(model.snapshot.lastAudit.map { "Última verificação: \(Fmt.relative($0).lowercased())" } ?? "Nenhuma verificação realizada")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button(model.snapshot.auditRunning ? "Verificando…" : "Verificar agora") { model.runAudit() }
                        .disabled(model.snapshot.auditRunning || model.snapshot.device?.isConnected != true)
                }
            } header: {
                Text("Sincronização")
            } footer: {
                Text("As alterações são copiadas em segundos. A verificação complementar confere todas as pastas periodicamente, para o caso de algum evento do sistema ter sido perdido. A verificação de integridade compara o conteúdo dos arquivos e corrige cópias divergentes.")
            }

            Section {
                Toggle("Pedir confirmação antes de exclusões em grande quantidade", isOn: $policy.enabled)
                Stepper("Limite: \(Fmt.count(policy.maxFiles)) arquivos", value: $policy.maxFiles, in: 100...100_000, step: 100)
                    .disabled(!policy.enabled)
                Picker("Ou mais de", selection: $policy.maxFraction) {
                    Text("25% da pasta").tag(0.25)
                    Text("50% da pasta").tag(0.5)
                    Text("75% da pasta").tag(0.75)
                }
                .disabled(!policy.enabled)
            } header: {
                Text("Proteção")
            } footer: {
                Text("Exclusões normais do dia a dia acontecem automaticamente. A confirmação só é pedida quando uma quantidade fora do comum de arquivos deixaria de existir no espelho.")
            }
            .onChange(of: policy) { _, v in if loaded { model.service?.setMassDeletionPolicy(v) } }

            Section("Histórico") {
                Picker("Manter histórico por", selection: $retention) {
                    ForEach(Preferences.retentionChoices, id: \.self) { d in Text("\(d) dias").tag(d) }
                }
                .onChange(of: retention) { _, v in model.preferences.activityRetentionDays = v }
            }

            Section("Dispositivo de destino") {
                if let d = model.snapshot.device {
                    LabeledContent("Dispositivo", value: d.volume?.name ?? d.name)
                    if let v = d.volume { LabeledContent("Formato", value: v.fileSystemDescription) }
                    if let uuid = d.volume?.uuid { LabeledContent("Identificador", value: uuid).font(.caption.monospaced()) }
                }
                if let d = model.snapshot.device {
                    LabeledContent("Pasta padrão para novas cópias") {
                        HStack {
                            Text(defaultFolderLabel(d)).foregroundStyle(.secondary)
                            Button("Alterar…") {
                                guard let vol = d.volume?.path else { return }
                                DeviceFolderPicker.pick(volumePath: vol, message: "Escolha ou crie a pasta onde as novas cópias serão criadas.") { rel in
                                    if let rel { model.setDefaultFolder(rel) } else { NSSound.beep() }
                                }
                            }
                            .disabled(!d.isConnected)
                            if d.defaultFolder != d.rootName {
                                Button("Usar \(d.rootName)") { model.setDefaultFolder(nil) }
                            }
                        }
                    }
                    Text("Cada pasta pode ter seu próprio destino (menu da pasta › Alterar destino…). O Mirror só altera as pastas espelhadas; o restante do dispositivo nunca é tocado.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                HStack {
                    Button("Trocar dispositivo…") { model.showDeviceSetup = true }
                    if model.snapshot.device != nil {
                        Button("Deixar de usar este dispositivo…", role: .destructive) { confirmForget = true }
                    }
                }
            }

            Section("Sobre") {
                LabeledContent("Versão", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "desenvolvimento")
                Text("O Mirror funciona 100% offline. Não usa internet, contas, servidores nem coleta dados. Os arquivos no dispositivo ficam em pastas comuns, acessíveis pelo Finder mesmo sem o aplicativo.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Ajustes")
        .confirmationDialog("Deixar de usar este dispositivo?", isPresented: $confirmForget, titleVisibility: .visible) {
            Button("Deixar de usar", role: .destructive) { model.forgetDestination() }
        } message: {
            Text("O espelhamento para. Os arquivos que já estão no dispositivo serão mantidos.")
        }
        .onAppear {
            let p = model.preferences
            notifications = p.notificationsEnabled
            appearance = p.appearance
            interval = p.reconcileIntervalMinutes
            retention = p.activityRetentionDays
            weeklyAudit = p.weeklyAudit
            launchAtLogin = LoginItem.isEnabled
            policy = model.service?.massDeletionPolicy() ?? .default
            DispatchQueue.main.async { loaded = true }
        }
    }

    private func defaultFolderLabel(_ d: DeviceSnapshot) -> String {
        if d.defaultFolder == d.rootName { return "\(d.rootName) (recomendado)" }
        return d.defaultFolder.isEmpty ? "Raiz do dispositivo" : d.defaultFolder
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
