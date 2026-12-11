# Desenvolvimento

## Organização

```
sources/mirror-core/                 núcleo, sem interface (testável isoladamente)
  models/        Configuration, VolumeInfo, Activity (log + Issue), Status (snapshots)
  errors/        SyncFailure: classificação de errno por lado (origem/destino)
  storage/       SQLiteDatabase (wrapper mínimo), MirrorStore (atividade, log técnico, pendências,
                 estatísticas, exportação, retenção), ConfigStore (JSON atômico + .bak), Preferences
  device-manager/ VolumeInspector (statfs + URLResourceValues), DestinationValidator (identidade,
                 preparo, marcador), SystemEventsMonitor (NSWorkspace),
                 UnmountApproval (aprovação de ejeção), DeviceGate
  file-watcher/  FSEventsWatcher (stream único, nível de diretório)
  safety/        DestinationGuard, SourceValidator, ExclusionMatcher + NameFolding
  sync-engine/
    scanning/    TreeScanner (readdir + fstatat, nunca segue links)
    planning/    Planner (diff puro por diretório)
    execution/   DestinationOps (cópia segura, mkdir, remoção, rename), SyncRunner (um job)
    retry/       RetryPolicy
    integrity/   IntegrityAuditor (SHA-256 em streaming)
    SyncJob.swift  SyncScope, CancellationToken, JobProgress
  health-monitor/ HealthMonitor (decisões puras do watchdog)
  service/       MirrorService (orquestração: filas control/worker, agendamento, dispositivo,
                 eventos, notificações, snapshots)
sources/mirror/                     app SwiftUI
  app/           MirrorApp (cenas), AppModel (ponte @Observable), AppDelegate (ciclo de vida,
                 notificações, login), ScreenRenderer (apenas DEBUG)
  features/      overview, devices, folders, activity, settings, menu-bar, onboarding
  components/    StatusSymbol, FolderStatusBadge, CapacityBar, StorageBar, AttentionBanner, formatação;
                 WorkspaceLayout (margens, títulos, estados vazios, paleta, botão principal)
sources/mirror-presentation/         regras puras de apresentação, sem E/S e sem estado operacional;
                                     DestinationOption: única tradução da escolha de local para o motor
tests/mirror-presentation-tests/     projeções de conexão, autorização, caminhos e armazenamento
tests/mirror-core-tests/
scripts/         build-app.sh, make-dmg.sh, test.sh, make-icon.swift, make-dmg-background.swift
```

## Regras de código
- A interface só lê `StatusSnapshot` e chama comandos do `MirrorService`. Nunca faz E/S de arquivos
  (exceto abrir no Finder e exportar o histórico escolhido pelo usuário).
- Estado mutável do serviço: somente na fila `control` (`dispatchPrecondition` onde importa).
- E/S de sincronização: somente na fila `worker`, um job por vez.
- Toda escrita no destino passa por `DestinationOps`, que passa por `DestinationGuard`.
- Erros nunca são engolidos: viram pendência (`MirrorStore`) e/ou log técnico.
- Swift 6 com concorrência estrita. Release compila sem avisos. O renderizador exclusivo de DEBUG usa captura de sua própria janela via `CGWindowListCreateImage`, API depreciada no macOS 14; o compilador avisa nessa configuração. Essa ferramenta não integra o app distribuído.

## Ferramentas de depuração
- `MIRROR_TRACE=1` (build debug): ecoa o log técnico no stderr.
- `.build/debug/Mirror --render-screens <pasta> [dark]` (build debug): renderiza as telas com dados
  de exemplo em PNG e sai. Não existe no build release.
- Log técnico: Atividade › Exportar › Exportar log técnico; ou
  `sqlite3 ~/Library/Application\ Support/Mirror/mirror.sqlite "select * from techlog order by id desc limit 50"`.
