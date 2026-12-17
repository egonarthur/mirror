# Requisitos e rastreabilidade

Cada requisito do briefing aponta para onde é atendido e como é verificado.
Legenda de verificação: **T** = teste automatizado · **I** = teste de integração com imagem de disco ·
**M** = roteiro com hardware real ([HOMOLOGACAO.md](../development/HOMOLOGACAO.md)) · **R** = revisão de código/arquitetura.

## Diretrizes inegociáveis
| Requisito | Onde | Verificação |
|---|---|---|
| 100% offline, sem servidor, sem URL, sem conta, sem telemetria | Nenhum código de rede; nenhuma dependência externa (`Package.swift`) | R (`grep` por URLSession/Network: nenhum uso) |
| Sem versionamento/snapshots/compressão/formato proprietário | Cópia 1:1 com `fcopyfile` | R, T (`treesMatch` compara conteúdo byte a byte) |
| Sem sincronização bidirecional | Só `DestinationOps` escreve; só no destino | R, T (fingerprint da origem idêntico) |
| Arquivos acessíveis sem o app | Pastas comuns no local escolhido (recomendado: `<vol>/<pasta>`, pasta nova criada pelo Mirror) | I |

## Funcionamento (§4–§6)
| Requisito | Onde | Verificação |
|---|---|---|
| Reconhecer dispositivos externos, com nome, capacidade, uso, formato, conexão, leitura/gravação, UUID | `VolumeInspector`, `DeviceSetupView`, `DevicesView` | I (`inspector`) |
| Identidade não depende de nome/caminho; impostor com mesmo nome não recebe operações | `DestinationValidator` (UUID + token) | I (`apfsLifecycle` impostor) |
| Lembrar o dispositivo entre reinicializações | `config.json` | I |
| Não formatar/alterar dispositivos | Só a pasta `Mirror` (com `.mirror`) após escolha do dispositivo; cada associação autorizada à parte (D26) | R, I (outros dispositivos intocados) |
| APFS, exFAT, FAT, HFS+: nomes, maiúsc./minúsc., permissões, metadados, links, tamanho máximo | `FileSystemCapabilities`, `Planner` | T (planner), I (exFAT) |
| Múltiplas pastas de locais diferentes, estrutura preservada | `FolderMapping`, `SourceValidator` | T (`sameNameFolders`) |
| Unidirecional, nunca altera a origem | `DestinationGuard`, arquitetura | T (`initialClone` fingerprint) |
| Criar/modificar/excluir/renomear/mover arquivos e pastas; restaurar ausentes; reconciliar divergentes | `Planner` + `SyncRunner` | T (funcionais), T (`destinationDrift`) |
| Incremental, sem recópia | Comparação tamanho+mtime | T (`incremental`), benchmarks |
| Tempo real com consolidação de eventos | `FSEventsWatcher` + debounce 2 s / máx. 10 s | I |
| Alteração contínua não vira sincronização sem fim (1.5.0) | `ChurnMonitor` (D28) | T (`ChurnMonitorTests`), I |
| Eventos perdidos/duplicados/fora de ordem + reconciliação periódica | Escopos idempotentes; reconciliação a cada 1 h | T (`duplicateAndOutOfOrderScopes`) |

## Confiabilidade (§7)
| Requisito | Onde | Verificação |
|---|---|---|
| Classificar, preservar, registrar, reagendar, tentar de novo, seguir, verificar | `SyncFailure`, pendências em `MirrorStore` (tabela `issues`), `RetryPolicy`, `SyncRunner.perform` | T |
| Isolamento: falha de um arquivo não para os outros | `perform` por item | T (`unreadableFileIsolated`) |
| Falhas globais param só o afetado | `Abort.global` | T, I |
| Retry progressivo, sem loop infinito | `RetryPolicy` (teto 1 h), garantia de progresso (`postponeIssue`) | T (`retryPolicyIsBounded`, `postpone`, `issueUnderVanishedDirectory`) |
| Mensagens claras, estados distintos | `SyncFailure.message`, `OverallStatus`, `FolderStatus` | R |
| Reconexão automática, sem recriar ponto de montagem, ausência ≠ exclusão | `validateDevice`, `DestinationGuard.verifyRootAlive` | I |
| Reinício, repouso, encerramento inesperado | Reconciliação completa ao iniciar/acordar; temporários limpos; idempotência | T (`interruptedAndResumed`), M |
| Monitor de saúde sem watchdog agressivo | `HealthMonitor` (10 min sem progresso, bytes contam) | T (`healthMonitor`) |
| Idempotência | Planejamento sempre a partir do disco | T |
| Estado verdadeiro | `buildSnapshot`: "Tudo sincronizado" só sem nada pendente e após verificação | R, I |

## Segurança (§8)
| Requisito | Onde | Verificação |
|---|---|---|
| Proteção absoluta da origem | Arquitetura + `O_RDONLY` | T |
| Destino delimitado; nada fora da raiz; links não escapam | `DestinationGuard` (st_dev + realpath), remoção por `openat`/`unlinkat` com `O_NOFOLLOW` | T (`symlinkEscapeBlocked`, `guardRejectsOutside`) |
| Não adotar diretórios existentes sem consentimento | Marcador, `destinationStamp` (D23), `resolveAdoption` e confirmação na tela de destino | T, I |
| Escolha do local da cópia, incluindo raiz direta (1.0.5, 1.2.0) | `DestinationLayout`, `ManagedFolder`, `RootOwnership` (D22, D27) | T (`CustomDestinationTests`, `RootMirrorTests`), I |
| Ejeção normal só com pausa (1.2.2) | `UnmountApproval` (D20) | I (`ejectDuringLargeReplace`), M2 |
| Remover pasta não apaga cópia | `removeFolder` | R |
| Transferência em temporário + verificação + rename atômico | `DestinationOps.copyFile` | T (`interruptedAndResumed`) |
| Falha de leitura ≠ exclusão; *dataless* preservado | `DirListing.complete`, `Planner` | T (`unreadableSubdirectoryNeverDeletes`, planner) |
| Barreira de exclusão em massa | `MassDeletionPolicy`, `SyncRunner.runDeletions` | T (`massDeletion`, `normalDeletionsPass`) |
| Integridade proporcional | tamanho+mtime no caminho quente; SHA-256 semanal/manual | R (auditor) |
| Sem privilégios de administrador / acesso total ao disco | App não sandbox, seletor nativo, TCC padrão | R |

## Interface, logs, segundo plano (§9–§11)
| Requisito | Onde |
|---|---|
| Visão geral, Pastas, Dispositivo, Atividade, Ajustes | `sources/mirror/features/` |
| Exclusões opcionais explícitas, sem exclusões silenciosas | `ExclusionsEditor` em `FoldersView` (sugestões só ao clicar) |
| Histórico com filtros (data, pasta, arquivo, tipo, resultado) e detalhes | `ActivityView` |
| Atividade vs log técnico; persistentes; retenção; CSV/TXT | `MirrorStore` |
| Barra de menus com estados e ações; fechar ≠ encerrar | `MenuBarView`, `AppDelegate` |
| Abertura no login oficial | `SMAppService.mainApp` |
| Notificações relevantes, sem repetição | `notify` com limite de 1 por hora por assunto, agrupadas e sem som |
| Regras de exibição testáveis, sem E/S | `MirrorPresentation` | T (`mirror-presentation-tests`) |
