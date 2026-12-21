# Desenvolvimento

## Organização

Três módulos SwiftPM (`Package.swift`), cada um numa pasta de `sources/`, e uma pasta de testes para
cada módulo testável. Subpastas agrupam por responsabilidade; não há subpasta com um arquivo só.

```
sources/mirror-core/            MirrorCore: motor, sem interface, testável isoladamente
  models/          Configuration (config, marcador, MassDeletionPolicy), VolumeInfo, Activity (log + Issue),
                   Status (snapshots), DestinationPlans, SyncFailure (classificação de errno por lado)
  storage/         SQLiteDatabase (wrapper mínimo), MirrorStore (atividade, log técnico, pendências,
                   estatísticas, retenção), HistoryExport (CSV e TXT), ConfigStore (JSON atômico + .bak) e Preferences
  device-manager/  VolumeInspector (statfs + URLResourceValues), DestinationValidator (identidade, preparo,
                   marcador), DeviceGate (E/S de dispositivo com espera limitada), SystemEventsMonitor
                   (NSWorkspace), UnmountApproval (aprovação de ejeção)
  file-watcher/    FSEventsWatcher (stream único, nível de diretório), ChurnMonitor (alteração contínua)
  safety/          DestinationGuard (+ ManagedFolder), DestinationLayout, RootOwnership (modo raiz),
                   SourceValidator, ExclusionMatcher (+ NameFolding)
  sync-engine/     SyncJob (SyncScope, CancellationToken, JobProgress), TreeScanner (readdir + fstatat, nunca
                   segue links), SourcePreview, Planner (diff puro por diretório), SyncRunner (um trabalho),
                   ScopeIndex (cobertura de escopos), MoveResolver, DeletionExecutor, SyncIssueTracker,
                   DestinationOps (cópia segura, mkdir, remoção, rename, clone), RetryPolicy,
                   IntegrityAuditor (SHA-256 em streaming), FaultInjection (só testes)
  service/         MirrorService (estado, filas control/worker, ciclo de vida e comandos)
                   +Folders, +Device e +Destinations (pastas, dispositivo e locais das cópias)
                   +Configuration (persistência), +Scheduling (eventos e trabalhos), +Audit (integridade)
                   +Status (saúde, notificações e estado da interface), HealthMonitor, StatusBuilder
                   e SyncScheduler (escolha do próximo trabalho e horário)
sources/mirror-presentation/    MirrorPresentation: regras puras de exibição, sem E/S e sem estado;
                                DestinationOption é a única tradução da escolha de local para o motor;
                                SpaceAdvice decide o aviso de formato que desperdiça espaço
sources/mirror/                 Mirror: app SwiftUI
  app/             MirrorApp (cenas), AppModel (ponte @Observable), AppDelegate (ciclo de vida,
                   notificações, login), ScreenRenderer (só DEBUG)
  features/        OverviewView, OverviewProgress, FoldersView, DestinationSheets, SourceFilesView,
                   DevicesView, DeviceSetupView, ActivityView, SettingsView, MenuBarView
  components/      Components (formatação, selos de estado, barras de espaço), Identity (marca e glifos),
                   WorkspaceLayout (tipografia, ícones, margens, paleta, cartões, botões, avisos), MetalProgressBar
  resources/       Info.plist (modelo; build-app.sh preenche versão e build)
tests/mirror-core-tests/          motor, segurança, serviço, imagens de disco, simulação, desempenho
tests/mirror-presentation-tests/  projeções de conexão, autorização, caminhos e armazenamento
scripts/           build-app.sh, make-dmg.sh, test.sh, make-icon.swift, make-dmg-background.swift
docs/              GUIA (usuário), architecture/ (como e por quê), development/ (como desenvolver e testar)
```

## Regras de código
- A interface só lê `StatusSnapshot` e chama comandos do `MirrorService`. Nunca faz E/S de arquivos
  (exceto abrir no Finder e exportar o histórico escolhido pelo usuário).
- Estado mutável do serviço: somente na fila `control` (`dispatchPrecondition` onde importa).
- E/S de sincronização: somente na fila `worker`, um job por vez.
- Toda escrita no destino passa por `DestinationOps`, que passa por `DestinationGuard`.
- Erros nunca são engolidos: viram pendência (`MirrorStore`) e/ou log técnico.
- Swift 6 com concorrência estrita. Debug e release compilam sem avisos (1.5.0).
- Textos de interface em português brasileiro, sem jargão técnico; detalhes técnicos vão ao log técnico.
- Documentação muda junto com o código: `docs/` e o [CHANGELOG](../../CHANGELOG.md).

## Ferramentas de depuração
- `MIRROR_TRACE=1` (build debug): ecoa o log técnico no stderr.
- `.build/debug/Mirror --render-screens <pasta> [dark]` (build debug): renderiza as telas com dados
  de exemplo em PNG e sai. Use `--render-ux` para comparar as cinco abas em 860 × 560 e 1180 × 780.
  Acrescente `--reduce-motion` para simular a suspensão dos efeitos sem alterar ajustes do Mac.
  Esses recursos só existem na compilação de depuração.
- Log técnico: Atividade › Exportar › Exportar log técnico; ou
  `sqlite3 ~/Library/Application\ Support/Mirror/mirror.sqlite "select * from techlog order by id desc limit 50"`.
