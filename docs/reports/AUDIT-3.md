# Diagnóstico técnico — versão 1.0.1 → 1.0.2

> Etapa de homologação pedida após o relatório da 1.0.1. Escopo: decisão sobre o A-16, autorrecuperação
> interna, E/S de dispositivo na fila de controle (O-3), arquivos que nunca param de mudar, recuperação do
> banco de dados e da configuração, reescritas com mesmo tamanho e data, e ciclo de vida do aplicativo.
> Sem novas funcionalidades, sem versionamento, sem serviços ou supervisores externos.
>
> Este documento foi escrito **antes** das correções. A seção final ("Resultado") registra o que foi feito
> e medido.

Identificadores: `C-xx` (esta etapa). Criticidade com os mesmos critérios do AUDIT-2.

| Criticidade | Quantidade |
|---|---|
| Crítico | 0 |
| Alto | 4 (C-01, C-03, C-04, C-05) |
| Médio | 4 (C-02, C-06, C-07, C-08) |
| Baixo | 1 (C-09) |

Nenhum achado permite escrita, exclusão ou alteração de permissões na origem.

---

## 1. A-16 — decisão de produto

**Decisão (D16):** o Mirror é um aplicativo convencional. Não há LaunchAgent, LaunchDaemon, processo auxiliar,
supervisor ou instalação no sistema. A abertura automática na sessão usa somente `SMAppService.mainApp`
(o próprio app registrado como item de início, controlado pelo usuário em Ajustes do Sistema → Geral →
Itens de Início). Se o processo terminar inesperadamente, nada o reabre; na próxima abertura o Mirror faz
uma reconciliação completa (o estado verdadeiro é sempre lido do disco — D5).

Verificado no código: nenhuma ocorrência de `Process`, `posix_spawn`, `launchd`, `KeepAlive` ou plist
de agente em `sources/` e `scripts/`. O bundle contém um único executável. O A-16 deixa de ser
"pendência técnica" e passa a ser registrado como decisão consciente.

## 2. Autorrecuperação interna × supervisão externa

Mecanismos internos existentes (continuam todos ativos):

| Mecanismo | Onde | Situação |
|---|---|---|
| Reinício do monitoramento de arquivos (FSEvents) | `HealthMonitor` → `restartWatcher` | OK |
| Reconciliação periódica (15 min a 24 h) | `healthTick` | OK |
| Retomada após reconexão / repouso / notificação perdida | `validateDevice`, `healthTick` | OK |
| Novas tentativas com espera progressiva por classe de falha | `RetryPolicy`, `dueIssues`, `postponeIssue` | OK |
| Detecção de fila estagnada (trabalho pendente não agendado) | `HealthMonitor.kickScheduler` | OK |
| Cancelamento de trabalho sem progresso e abandono do worker travado | `HealthMonitor` | **C-02** |
| Isolamento de falha por item | `SyncRunner.perform`/`report` | OK |
| Revalidação periódica do dispositivo | `healthTick` | **C-01** (roda na fila de controle) |
| Sinal de vida para a interface | `AppModel.checkLiveness` | OK |

Falhas encontradas nesses mecanismos: C-01 e C-02.

## 3. O-3 — E/S de dispositivo na fila de controle

**C-01 · Alto · Uma chamada de disco bloqueada pode paralisar o serviço inteiro.**

Chamadas ao dispositivo (ou a outros discos externos) executadas na fila `control`:

| Chamada | Frequência |
|---|---|
| `VolumeInspector.inspect` em `buildSnapshot` (`statfs` + atributos do volume) | até 4×/s durante cópias; a cada publicação |
| `env.volumes()` (enumera **todos** os volumes externos e lê atributos de cada um) | validação, desmontagem, atualização |
| `DestinationValidator.validate` (lê o marcador, cria `.mirror/tmp`) | validação |
| `cleanTemporaryFiles`, `ensureRegistered`, `updateMarker` (lista e grava no dispositivo) | ao reconhecer o dispositivo; ao adicionar/remover pasta |
| `DestinationGuard.isRootAlive` | a cada 30 s (monitor de saúde) |
| `addFolder` (lê o marcador e lista pastas no dispositivo), `prepare` (cria a área do espelho) | comandos do usuário |

Um disco com defeito, um cabo com mau contato ou um disco rígido acordando podem manter uma chamada
bloqueada no núcleo do sistema por dezenas de segundos ou indefinidamente (chamada não interrompível).
Consequências, uma a uma:

| Pergunta | Resposta (1.0.1) |
|---|---|
| Bloquear a interface? | **Não diretamente**: a interface recebe estados de forma assíncrona e nunca espera o serviço. **Mas** `Cmd+Q` chama `stop()`, que faz `control.sync`: **o encerramento trava** junto. |
| Impedir o processamento de eventos? | **Sim.** FSEvents e notificações do sistema são entregues na fila `control`. |
| Impedir o reconhecimento de dispositivos? | **Sim.** Além disso, `env.volumes()` toca em todos os discos externos: um pen-drive com defeito que **não** é o destino também bloqueia. |
| Bloquear sincronizações independentes? | **Sim.** O agendador roda na fila `control`. |
| Impedir a recuperação automática? | **Sim.** O monitor de saúde é um temporizador da própria fila `control`. |
| Comprometer o monitoramento de saúde? | **Sim**, pelo mesmo motivo. |
| Impedir o cancelamento? | **Sim.** Pausar, sincronizar agora etc. passam pela fila `control`. |
| Parecer ativa estando travada? | **Parcialmente mitigado** na 1.0.1: sem estado novo por 3 min, a interface mostra "O Mirror não está respondendo". |

**Correção proposta (mínima, sem refatoração ampla):** toda E/S de dispositivo feita pela fila de controle
passa por um **portão de dispositivo** (`DeviceGate`): uma única fila serial dedicada, espera **limitada**
(30 s, acima do tempo de um disco rígido acordar) e, enquanto uma chamada anterior continuar presa, as novas
**falham imediatamente**, sem criar threads. A fila de controle nunca fica bloqueada por mais que esse
limite e, depois disso, nunca mais por aquele travamento. O estado passa a "Um disco conectado ao Mac não
está respondendo" (atenção), o trabalho em andamento é cancelado e, quando a chamada presa finalmente
retorna, o dispositivo é revalidado automaticamente. A capacidade exibida passa a vir de um valor em cache
(atualizado a cada 30 s e ao fim de cada trabalho), e não de consultas a cada publicação. `stop()` deixa de
esperar a fila de controle sem limite. Garantias preservadas: estado confinado à fila `control`; trabalhos no
`worker`; identidade conferida pelo marcador; nenhuma escrita fora da raiz gerenciada.

**C-02 · Médio · Abandono de worker sem limite.** Quando um trabalho ignora o cancelamento por 2 min
(preso no sistema), o monitor cria uma nova fila `worker`. Se o travamento se repetir (mesmo arquivo, mesmo
disco), cada ciclo deixa mais uma thread presa, com descritores abertos — crescimento sem limite.
**Correção:** no máximo um worker abandonado por vez. Se ele ainda estiver preso quando outro abandono
seria necessário, o Mirror não cria nada novo: mostra o estado de disco que não responde e espera.

## 4. Arquivos que nunca param de mudar

**C-03 · Alto · A cópia "sem estabilidade" pode substituir uma cópia íntegra por um estado intermediário.**

Comportamento da 1.0.1 (A-07): depois de 3 tentativas, um arquivo modificado há menos de 2 s é copiado
desde que tamanho, data de modificação e inode não mudem **durante** a cópia.

- *Como a consistência é garantida?* Cópia para temporário, confirmação de gravação, conferência de
  tamanho/data/inode antes e depois, `rename` atômico. Isso garante que os bytes instalados correspondem a
  um instante em que o arquivo não mudou durante a leitura.
- *O que não é garantido:* que o aplicativo que grava o arquivo **terminou**. Um programa que grava em
  blocos com pausas (download, exportação, salvamento progressivo) produz, numa pausa, um arquivo que não
  muda durante uma cópia curta — e esse estado intermediário era **instalado no lugar da cópia anterior
  íntegra**.
- *Alterações durante a leitura:* detectadas por tamanho e data de modificação. Um programa que reescreve
  o conteúdo e **restaura a data** (alguns sincronizadores, `touch -r`, ferramentas de cópia) não era
  detectado; o `ctime` (alteração de estado, que o próprio sistema atualiza e nenhum programa consegue
  restaurar) não era conferido.
- *Desperdício:* um arquivo grande que muda a cada poucos segundos (imagem de máquina virtual, banco de
  dados) era copiado por inteiro a cada evento, para no fim ser descartado.

**Correção:**
1. Nenhuma cópia é instalada sem que o arquivo esteja estável há pelo menos 2 s antes de começar
   (a exceção do A-07 foi removida) e sem que tamanho, data, **ctime** e inode sejam iguais antes e depois.
2. Durante a cópia, a origem é conferida a cada 64 MiB; se mudou, a cópia é interrompida logo (o temporário
   é descartado e a cópia anterior permanece).
3. Novas tentativas com espera progressiva (3 s → 5 min → até 30 min). Um arquivo grande com histórico de
   "alterado durante a cópia" não é recopiado a cada evento: aguarda o horário da próxima tentativa.
4. A pendência continua visível como "Aguardando o arquivo terminar de ser salvo" (a pasta **não** aparece
   como sincronizada). Depois de 6 h sem conseguir uma cópia estável, passa a "precisa de atenção", com uma
   explicação clara (o arquivo está aberto em outro aplicativo; a cópia anterior foi preservada). Os demais
   arquivos continuam sendo processados normalmente.

## 5. Recuperação do banco de dados e da configuração

O que fica onde:

| Informação | Local | Perdida se o banco for recriado? |
|---|---|---|
| Pastas, mapeamento origem → destino, exclusões, política de exclusões | `config.json` (+ `config.json.bak`) | Não |
| Identidade do dispositivo (UUID + token) | `config.json` e marcador no dispositivo | Não |
| Preferências | `UserDefaults` | Não |
| Histórico, log técnico, pendências, estatísticas por pasta | banco SQLite | **Sim** |

- Configurações, identidade e associação origem/destino **não** dependem do banco.
- Pendências: recalculadas pela reconciliação completa que sempre ocorre ao iniciar.
- **C-05 · Alto · A barreira de exclusões em massa dependia das estatísticas do banco.** O denominador
  da regra de proporção era `max(arquivos vistos no espelho nesta passada, estatística salva)`. Arquivos
  **dentro** de pastas a excluir não eram contados como parte do espelho. Sem a estatística (banco
  recriado, primeira passada depois de reutilizar uma cópia existente), a exclusão de uma pasta inteira
  com até 1.000 arquivos — mesmo sendo 100% do espelho — **não era retida**. **Correção:** o tamanho do
  espelho considerado passa a incluir os arquivos das pastas a excluir; a regra deixa de depender do
  histórico.
- O banco danificado já era preservado (`mirror.unreadable-<data>.sqlite`). Mantido.
- **C-04 · Alto · Configuração restaurada do backup retomava exclusões automaticamente.** Se
  `config.json` estiver ilegível, a cópia anterior (`.bak`) é usada — ela pode estar uma alteração atrás
  (pasta removida, exclusões ou mapeamento diferentes). Além disso, o arquivo danificado **não era
  preservado**: a gravação seguinte copiava o arquivo danificado por cima do `.bak` bom. **Correção:** o
  arquivo ilegível é movido para `config.unreadable-<data>.json`; as pastas da configuração restaurada
  entram em **revisão**: cópias continuam, mas **qualquer** exclusão no espelho aguarda confirmação até que
  (a) uma reconciliação completa termine sem nenhuma exclusão necessária — o que comprova que o
  mapeamento corresponde ao conteúdo do espelho — ou (b) o usuário confirme as exclusões. A revisão é
  gravada na configuração e sobrevive a reinícios.

## 6. Alterações com mesmo tamanho e data

Situação na 1.0.1:

| Pergunta | Resposta |
|---|---|
| Frequência | Semanal (padrão), só com o app ocioso, depois de todo o trabalho pendente. |
| Todos os arquivos são contemplados? | Sim, numa rodada completa (exceto arquivos não baixados da nuvem e itens excluídos). |
| Algum arquivo pode ficar indefinidamente sem verificação? | **Sim** (C-06). |
| Retomada após interrupção | Só na memória e por **posição**: perdida ao reiniciar o app; inserções/remoções deslocam a posição e pulam arquivos. |
| Impacto proporcional? | Lê todo o conteúdo uma vez por semana (origem + dispositivo), sem cache, com prioridade baixa. Proporcional ao volume de dados, não a eventos. |
| Divergências corrigidas? | Sim, quando a recópia funciona. **Não**, quando a recópia falha (C-06e). |

**C-06 · Médio · A verificação de integridade podia nunca alcançar alguns arquivos.**
(a) A rodada só começava quando **todas** as pastas estivessem verificadas; uma pasta com a origem
indisponível ou com exclusões aguardando confirmação bloqueava a verificação de todas, indefinidamente.
(b) O ponto de retomada ficava só na memória: com reinícios frequentes do app, os arquivos do fim da ordem
podiam nunca ser verificados. (c) Retomada por posição: inserções e remoções deslocavam a posição.
(d) Qualquer evento de arquivo cancelava a verificação **no meio do arquivo**: numa pasta com alteração
constante, um arquivo grande nunca terminava de ser verificado. (e) Uma recópia que falhava virava uma
pendência comum; a sincronização seguinte via metadados iguais, não copiava nada e registrava
"foi sincronizado" — **registro falso**, divergência mantida até a semana seguinte.

**Correção:** a verificação passa a ser **por pasta** (cada pasta disponível é verificada quando vence,
sem depender das outras); o ponto de retomada é o **caminho** do último arquivo verificado e é gravado no
banco periodicamente; eventos de arquivo pedem que a verificação **ceda a vez ao fim do arquivo atual**
(pausa, sincronização, desconexão e encerramento continuam interrompendo na hora); uma recópia que falha
marca a cópia no dispositivo com data inválida, o que a torna "diferente" para a sincronização comum, que a
recopia com novas tentativas e só registra "sincronizado" quando a cópia de fato acontece.

**C-07 · Médio · Estratégia complementar (detecção dirigida).** Toda gravação de conteúdo atualiza o
`ctime` do arquivo de origem, e nenhum programa consegue restaurá-lo. Se a origem tem `ctime` posterior
ao da cópia no dispositivo (gravada pelo Mirror) e tamanho e data iguais, o arquivo **pode** ter sido
reescrito preservando a data. Esses arquivos — e só eles — têm o conteúdo comparado (SHA-256) durante a
reconciliação normal; iguais, a cópia é "carimbada" (seu `ctime` avança) e não é verificada de novo;
diferentes, são recopiados. Custo zero de E/S adicional para os demais (o `ctime` já vem da listagem).
Limitado por trabalho (2.000 arquivos / 4 GiB); o restante fica para a passada seguinte. Ativo quando origem
e dispositivo são APFS ou HFS+ (exFAT/FAT32 não mantêm `ctime` confiável — nesses, a verificação semanal
continua sendo a rede de proteção). Hora do sistema adiantada: `ctime` no futuro é ignorado (evita
recópias repetidas).

## 7. Ciclo de vida do aplicativo

| Situação | Comportamento (código) | Achado |
|---|---|---|
| Abrir | Serviço inicia, reconcilia tudo | OK |
| Fechar a janela | App continua, só na barra de menus (sem ícone no Dock) | OK |
| Reabrir a janela | Menu → Abrir o Mirror, ou clique no app | OK |
| Minimizar / ocultar | Serviço independe da janela | OK |
| Janela fechada por muito tempo | Processo em segundo plano sem janela é candidato ao **App Nap** (redução de CPU/E/S e atraso de temporizadores) | **C-08a** |
| Encerrar pelo Mirror ou `Cmd+Q` | Pergunta e encerra; `stop()` cancela o trabalho | `stop()` podia travar (C-01) |
| Encerrar pelo Monitor de Atividade ("Encerrar") | Pedido externo de encerramento mostrava a confirmação; no modo barra de menus ela pode ficar atrás de outras janelas e o processo parece não encerrar | **C-08b** |
| Forçar encerramento / falha | Processo termina; nada o reabre (D16); temporários removidos na próxima passada | OK |
| Iniciar na sessão (SMAppService) | Inicia oculto | Se o menu nunca for aberto, o `AppDelegate` não tinha referência ao serviço: o encerramento não parava o serviço de forma ordenada | **C-08c** |
| Repouso / despertar | Cancela e retoma; notificação de despertar perdida é recuperada | OK |
| Desconexão / reconexão | Revalidação por notificação e periódica | OK (C-01 para o caso de disco travado) |
| Processos órfãos | Nenhum processo filho é criado | OK |

**C-08 · Médio.** (a) Enquanto houver trabalho em andamento, o serviço declara uma atividade ao sistema
(`ProcessInfo.beginActivity`, sem impedir o repouso), o que impede o App Nap só durante a cópia; ocioso, o
app pode ser reduzido normalmente. (b) Um pedido de encerramento vindo de outro processo (Monitor de
Atividade, Dock, script) é atendido sem perguntar; a confirmação permanece para `Cmd+Q` e para o botão
"Encerrar o Mirror". (c) A referência ao modelo é atribuída na criação do app, não ao exibir uma janela.

**C-09 · Baixo.** O temporário do marcador (`volume.json.partial`) ficava em `.mirror/tmp`, cuja limpeza o
remove; e a limpeza de temporários ao reconhecer o dispositivo rodava na fila de controle, ao mesmo tempo
que um trabalho cancelado ainda podia estar terminando no worker. **Correção:** o temporário do marcador
passa para `.mirror/`; a limpeza de temporários fica só com o worker (início de toda passada completa).

## Resultado (após as correções)

| Achado | Severidade | Situação | Teste |
|---|---|---|---|
| C-01 E/S de dispositivo na fila de controle | Alto | Corrigido: `DeviceGate` (D17), `stop()` com prazo | `deviceGate`, `hungDisk` (imagem) |
| C-02 Acúmulo de workers abandonados | Médio | Corrigido: no máximo um | `stuckWorkerIsBounded` (imagem) |
| C-03 Cópia "sem estabilidade" após 3 tentativas | Alto | Corrigido: removida; `ctime` conferido; reconferência a cada 64 MiB; arquivo grande ocupado não bloqueia | `rewriteDuringCopyWithRestoredDate`, `sourceWatchDuringCopy`, `bigBusyFileWaitsForItsRetry`, `busyAttentionThreshold`, A-07 reescrito |
| C-04 Configuração restaurada sem revisão | Alto | Corrigido: arquivo ilegível preservado; pastas em revisão retêm exclusões | `restoredConfigurationHoldsDeletions` (imagem), teste de configuração ampliado |
| C-05 Barreira dependente do histórico | Alto | Corrigido: denominador pelo espelho real | `massDeletionWithoutHistory` |
| C-06 Verificação de integridade global e por posição | Médio | Corrigido: por pasta, retomada por caminho, cede a vez, progresso persistido, reparo honesto | `traversalOrder`, `auditResumeByPath`, `auditYieldsBetweenFiles`, `auditCheckpoints`, `failedRepairIsRetriedHonestly`, A-10 reescrito |
| C-07 Reescrita com mesmo tamanho e data | Médio | Corrigido em APFS/HFS+ (detecção por `ctime`); exFAT/FAT32 cobertos pela verificação semanal | `sameSizeSameDateRewriteDetected`, `changeTimeDisabledWithoutTrustworthyCtime`, `changeTimeRule` |
| C-08 Ciclo de vida (App Nap, encerramento externo, início oculto) | Médio | Corrigido no código; **não verificado fisicamente** (M11) | — (depende do sistema) |
| C-09 Temporário do marcador / limpeza concorrente | Baixo | Corrigido | coberto pelas suítes de imagem |

Validação de reversão: desfazendo temporariamente as correções de C-03 (`ctime`), C-05 e C-06 (reparo
falho), os testes correspondentes falham exatamente no defeito descrito; restauradas, passam.

Achado da bateria longa (semente 121): não é defeito do produto — ver
[VALIDATION.md](VALIDATION.md#versão-102--homologação-2026-12-10).

Números completos e o que **não** foi executado: [VALIDATION.md](VALIDATION.md).

