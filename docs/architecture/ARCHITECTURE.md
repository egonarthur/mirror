# Arquitetura — Mirror

> Documento estrutural: o que o Mirror é, como está montado e por quê. Atualize-o quando uma decisão
> mudar e registre a mudança no [CHANGELOG](../../CHANGELOG.md).

## 1. Entendimento do produto

Mirror é um utilitário de barra de menus para macOS que mantém **pastas escolhidas do Mac espelhadas,
em sentido único, em um dispositivo externo** (SSD, HD, pen-drive). O Mac é sempre a fonte da verdade.
Os arquivos no destino ficam em formato original, em pastas comuns, legíveis pelo Finder sem o app.

Não é backup versionado, não é nuvem, não é sincronização bidirecional. É um espelho físico, local,
contínuo, que precisa funcionar por semanas sem intervenção e **nunca** pode pôr em risco a origem,
outros dados do dispositivo ou apagar cópias por engano.

**Princípio:** máxima confiabilidade, mínima complexidade, controle integral sobre os arquivos.
**Experiência:** conectar, escolher, esquecer. A simplicidade fica na interface; a robustez, no motor.
"Tudo sincronizado" só aparece quando é verdade.

**Fora de escopo, por decisão:** versões antigas, lixeira ou restauração; sincronização nos dois
sentidos; vários dispositivos de destino ao mesmo tempo (D10); clonar o sistema, formatar ou particionar;
formatos proprietários, compressão ou criptografia própria.

**Fluxo de uso:** escolher o dispositivo (o Mirror cria nele só a pasta `Mirror` com a área de controle)
→ escolher uma pasta do Mac → escolher onde a cópia fica no dispositivo e autorizar → primeira cópia →
depois, alterações em segundos. O app fica na barra de menus e retoma sozinho depois de desconexões,
repouso e reinícios. O passo a passo para o usuário está no [GUIA](../GUIA.md).

### Regra permanente e inegociável: indisponibilidade não é exclusão (1.0.4)

> **A indisponibilidade de um dispositivo ou diretório jamais deve ser interpretada como ausência
> legítima de seus arquivos.**
>
> O Mirror se adapta à disponibilidade do dispositivo; nunca compromete dados em razão dela.

Consequências obrigatórias para qualquer código, atual ou futuro:
- Só uma exclusão **observada na origem**, que foi listada **por completo e sem erro**, pode gerar a
  exclusão correspondente no espelho. Mesmo assim ela passa pela barreira de exclusões em massa.
- Nenhuma das situações abaixo gera exclusão no destino. Cada uma tem um tratamento próprio:
  - pasta de origem inacessível, sem permissão, desmontada, substituída ou com arquivos não baixados (*dataless*);
  - falha de leitura;
  - destino ejetado, desconectado, sem energia, sem resposta, desmontado, com caminho de montagem
    alterado ou trocado por outro dispositivo;
  - falha de gravação.
- Antes de qualquer gravação, substituição, movimento ou exclusão no destino, a identidade do
  dispositivo (marcador) e a pertença do caminho à raiz gerenciada são reconferidas no próprio
  dispositivo (`DestinationGuard`). Nada é gravado fora da raiz gerenciada nem no disco interno.
- A segurança não depende de avisos do sistema (ejeção, desligamento). Toda gravação é atômica e
  durável por construção (temporário, confirmação, `rename`), e cada abertura do app reconcilia a partir
  do disco antes de afirmar que tudo está sincronizado.

## 2. Ambiente de desenvolvimento (levantado em 09/12/2026)

| Item | Encontrado | Consequência |
|---|---|---|
| Hardware | Apple Silicon (arm64) | Build arm64 nativo |
| macOS | 26 | SDK 26 disponível |
| Xcode | **Não instalado** (só Command Line Tools) | Projeto em **Swift Package Manager**; o `.app` é montado por script (`scripts/build-app.sh`). Xcode não é necessário. |
| Swift | 6.x | Swift 6, concorrência estrita |
| XCTest | **Indisponível** nas CLT | Testes com **Swift Testing** (`import Testing`), que está nas CLT mas fora do caminho padrão — `scripts/test.sh` passa os caminhos. |
| rsync | `/usr/bin/rsync` = **openrsync**, protocolo 29 | Ver §5 — reprovado como motor. |
| Dispositivo real | SSD pessoal do desenvolvedor (APFS) | **Nunca usado em testes destrutivos.** Testes usam imagens de disco (`hdiutil`). |

## 3. Versão mínima do macOS: 14.0 (Sonoma)

- `MenuBarExtra`, `SMAppService`, `Window` scene: macOS 13+.
- Framework `Observation` (`@Observable`): macOS 14+. Simplifica a ponte motor → interface.
- `F_BARRIERFSYNC`: macOS 11+.
- O Mac alvo (M2) roda qualquer versão ≥ 13; 14 é o piso razoável com Observation.

## 4. Stack definitiva

| Tecnologia | Uso | Decisão |
|---|---|---|
| Swift 6 + SwiftUI | App e motor | ✅ |
| FSEvents (C API) | Monitoramento de origem, nível de diretório | ✅ |
| **rsync** | — | ❌ **Substituído** (§5) |
| `fcopyfile(3)` / `removefile(3)` / `rename(2)` | Cópia, exclusão e substituição atômica | ✅ primitivas consolidadas da libSystem |
| Disk Arbitration | Só a **aprovação de desmontagem** (`DARegisterDiskUnmountApprovalCallback`), para liberar o destino antes de qualquer ejeção (1.0.4, D20) | ✅ restrito. Identificação de volumes continua com `URLResourceValues` + `statfs` |
| NSWorkspace | montagem, desmontagem, `willUnmount`, repouso/despertar | ✅ |
| SQLite (libsqlite3 do sistema) | Atividade, log técnico, pendências, estatísticas | ✅ sem dependência externa |
| JSON em Application Support | Configuração (destino, pastas, exclusões) | ✅ dado estruturado e versionado; gravação atômica |
| UserDefaults | Preferências simples (intervalo, notificações, aparência, retenção) | ✅ |
| SMAppService.mainApp | Abrir ao iniciar sessão | ✅ |
| MenuBarExtra | Barra de menus | ✅ |
| CryptoKit (SHA-256) | Auditoria de integridade | ✅ |
| Swift Testing | Testes | ✅ (XCTest indisponível sem Xcode) |
| UserNotifications | Alertas relevantes | ✅ |

Dependências externas: **nenhuma**.

## 5. Por que não rsync (justificativa técnica)

O `rsync` do macOS 26 é o **openrsync** (reimplementação BSD, protocolo 29). Testado aqui:

1. **Falha de segurança comprovada**: com `--delete`, quando um subdiretório da origem ficou ilegível
   (`chmod 000`), o openrsync emitiu um *warning* e **apagou as cópias desse subdiretório no destino**.
   O rsync GNU 3.x pula exclusões após erro de E/S; o openrsync não. Isso viola diretamente a §8.4
   do requisito ("falha de leitura não pode virar exclusão").
2. Saída textual (`--itemize-changes`) com formato próprio — classificar erros por arquivo exigiria
   *parsing* frágil de stderr.
3. Não há como validar a identidade do volume entre operações, nem segurar exclusões em massa
   para confirmação, nem distinguir "arquivo não materializado (iCloud)" de "excluído".
4. Em cópia local→local o rsync já usa `--whole-file`: o algoritmo delta (o seu grande trunfo)
   não traz benefício aqui.

**Alternativa adotada:** motor próprio **fino**, que *não* reimplementa cópia de dados: usa
`fcopyfile(3)` (mesma primitiva do Finder/`cp`, trata xattrs, resource forks e AppleDouble em exFAT),
`removefile(3)` (remoção recursiva sem seguir links) e `rename(2)` (substituição atômica). O que é
nosso é o **planejamento** (diff de metadados) e as **regras de segurança** — exatamente o que o
rsync não oferece com garantia.

## 6. Arquitetura proposta

```
┌──────────────────── Mirror.app (SwiftUI) ───────────────────┐
│ MenuBarExtra │ Janela: Visão geral · Pastas · Dispositivo · │
│              │ Atividade · Ajustes                          │
│    AppModel (@Observable, MainActor)  ·  MirrorPresentation │
└──────────────▲──────────────────────────────┬───────────────┘
   StatusSnapshot (valor imutável, ≤4 Hz)     │ comandos
┌──────────────┴──────────────────────────────▼───────────────┐
│ MirrorCore (biblioteca, sem UI, testável)                   │
│                                                             │
│  MirrorService ── fila serial "control" (todo o estado)     │
│   ├ ConfigStore (JSON) · Preferences (UserDefaults)         │
│   ├ SystemEventsMonitor (NSWorkspace) · UnmountApproval (DA)│
│   ├ DeviceGate → VolumeInspector · DestinationValidator     │
│   ├ FSEventsWatcher · ChurnMonitor                          │
│   ├ agendamento: escopos sujos, debounce, RetryPolicy,      │
│   │   reconciliação periódica, verificação de integridade   │
│   ├ HealthMonitor (watchdog brando)                         │
│   └ fila serial "worker" (toda a E/S de sincronização)      │
│        SyncRunner: TreeScanner → Planner (puro) →           │
│        DestinationOps (cópia, rename, remoção) ·            │
│        MassDeletionPolicy · IntegrityAuditor                │
│        DestinationGuard · RootOwnership · SyncFailure       │
│  MirrorStore (SQLite): atividade · log técnico · pendências │
└─────────────────────────────────────────────────────────────┘
```

**Modelo de concorrência** — deliberadamente simples e previsível:
- Uma fila serial *control* possui todo o estado mutável do serviço (sem *locks* espalhados).
- Uma fila serial *worker* executa a E/S. **Uma única operação de sincronização por vez** sobre
  o destino: elimina por construção operações concorrentes conflitantes.
- E/S bloqueante não roda no *pool* cooperativo do Swift (que tem poucas threads); roda na thread
  dedicada do worker. Total de threads do app fica constante.
- A fila *control* não faz E/S de dispositivo diretamente: leituras e gravações pequenas (volumes,
  validação, marcador, raiz, espaço livre) passam pelo **portão de dispositivo** (`DeviceGate`, fila serial
  própria, espera máxima de 30 s, falha imediata enquanto uma chamada anterior estiver presa). Assim um
  disco travado no sistema nunca paralisa eventos, agendamento, monitor de saúde, cancelamento ou
  encerramento (1.0.2). No pior caso ficam presas uma thread do portão e um worker abandonado — nunca mais.
- Cancelamento por *flag* atômica verificada entre operações e no *callback* de progresso do `fcopyfile`.
- Interface recebe *snapshots* imutáveis; nunca toca no sistema de arquivos diretamente.

## 7. Decisões arquiteturais

Resumo de cada decisão, com a versão em que entrou ou mudou. Uma decisão revista mantém o número e
registra a revisão.

| # | Decisão | Justificativa |
|---|---|---|
| D1 | SwiftPM, sem Xcode | Ambiente não tem Xcode; SwiftPM compila SwiftUI normalmente. |
| D2 | Motor próprio fino sobre `fcopyfile`/`rename`/`removefile` | §5. |
| D3 | Filas seriais em vez de *actors* no núcleo | E/S bloqueante longa + callbacks C (FSEvents, copyfile). Filas dão ordem total e zero reentrância. |
| D4 | FSEvents por diretório (sem `FileEvents`) | Volume de eventos 10–100× menor; o motor sempre re-lista o diretório, então o detalhe por arquivo é redundante. |
| D5 | Sem índice persistente de arquivos | O estado verdadeiro é sempre lido do disco (origem e destino). Menos estado = menos inconsistência. `stat` de 100 mil arquivos custa segundos. |
| D6 | Temporários em `<raiz>/.mirror/tmp`, no próprio volume | `rename(2)` atômico; temporários isolados, limpos na inicialização. |
| D7 | Exclusões adiadas e contadas antes de executar | Permite a barreira de exclusão em massa. |
| D8 | Identidade = UUID do volume **e** token aleatório gravado no volume | Nome e caminho nunca identificam. Volume sem UUID só é aceito com token + capacidade iguais. |
| D9 | App não-sandbox, assinatura *ad-hoc* | Sandbox exigiria entitlements e assinatura de desenvolvedor. Acesso a pastas via seletor nativo; TCC pede permissão quando necessário. |
| D10 | Um dispositivo de destino ativo | Requisito fala em "o dispositivo"; reduz estados. Multidestino fica fora de escopo. |
| D11 | Disk Arbitration só para aprovar desmontagens (revista na 1.0.4) | Identificação e eventos de montagem continuam com `NSWorkspace`/`statfs` (§4). Ver D20. |
| D12 | Identidade reconferida pelo marcador a cada trabalho, antes de exclusões e de reparos (1.0.1) | `st_dev` e ponto de montagem podem ser herdados por outro disco; a guarda por `st_dev` sozinha não basta. |
| D13 | Confirmação de gravação por formato: barreira em APFS/HFS+, descarga completa em exFAT/FAT32; sem confirmação, nada é instalado (1.0.1) | Formatos sem *journaling* não ordenam dados e `rename` com barreira. Durabilidade em lote foi rejeitada. |
| D14 | Estado do dispositivo revalidado periodicamente pelo monitor de saúde, não só por notificações (1.0.1) | Notificações podem ser perdidas; um app "normal" que não sincroniza é a pior falha. |
| D15 | Injeção de falhas só para testes, por raiz gerenciada (`FaultInjection`) (1.0.1) | Permite simular falhas de gravação/confirmação/rename/remoção em testes paralelos; inativa no app (uma leitura atômica). |
| D16 | Aplicativo convencional, sem supervisor (1.0.2) | Decisão de produto (antigo A-16): sem LaunchAgent/LaunchDaemon, processo auxiliar ou reabertura automática. Início na sessão só por `SMAppService.mainApp`. Autorrecuperação existe **dentro** do processo (monitor de saúde, revalidação, novas tentativas); nada supervisiona a existência do processo. Após falha, a próxima abertura reconcilia tudo a partir do disco (D5). |
| D17 | Portão de dispositivo com espera limitada para a E/S da fila de controle (1.0.2) | Uma chamada presa no núcleo não é interrompível; o portão limita o tempo de espera, impede acúmulo de threads e revalida sozinho quando ela volta. Mudança mínima: o código de controle continua síncrono. |
| D18 | Instalação de cópia exige estabilidade antes e identidade igual depois, incluindo `ctime` (1.0.2) | A cópia "sem estabilidade" da 1.0.1 podia instalar um estado intermediário no lugar de uma cópia íntegra. `ctime` não pode ser restaurado por programas. |
| D19 | Detecção dirigida por `ctime` + verificação de integridade por pasta, retomável por caminho (1.0.2) | Reescritas com mesmo tamanho e data são achadas na reconciliação seguinte sem ler arquivos inalterados; a verificação semanal continua como rede de proteção, inclusive em exFAT/FAT32. Sem índice persistente de arquivos (D5 mantida). |
| D20 | Ejeção normal exige pausa (1.2.2) | Disk Arbitration consulta o Mirror antes de desmontar um destino pronto. A fila de controle verifica a pausa global e aguarda nova tentativa se ainda houver operação em curso. O Mirror orienta o usuário quando recusa o pedido. Remoção física e desmontagem forçada podem contornar a aprovação. |
| D21 | Identidade reconferida imediatamente antes de cada substituição, movimento e exclusão (1.0.4) | D12 conferia o marcador no início de cada trabalho. Entre esse momento e uma operação, outro disco ligado na mesma porta pode herdar o mesmo `st_dev` e o mesmo caminho de montagem. Custo: uma leitura do marcador (poucos µs) por operação. Depois da conferência, o `rename` fica preso ao dispositivo verificado (temporário em outro disco falha com `EXDEV`) e a exclusão de diretórios usa descritores abertos nele. |
| D22 | Destino por associação, cada uma confinada à sua própria pasta (1.0.5) | O usuário escolhe onde fica cada cópia: dentro de `Mirror/` (padrão na 1.0.5; desde a 1.2.0 a opção recomendada é uma pasta nova, criada pelo Mirror no primeiro nível do dispositivo com o nome da origem), na raiz do dispositivo (`/Volumes/SSD/Projetos`) ou em qualquer pasta, criada pelo seletor nativo. O destino é guardado **relativo à raiz do volume**, de modo que outro ponto de montagem não muda nada. Cada trabalho recebe um contexto restrito (`DestinationContext.managedPath`): a guarda aceita somente a pasta da associação e, para temporários e marcador, exatamente `Mirror/.mirror` e `Mirror/.mirror/tmp`. A própria pasta gerenciada nunca é item de exclusão ou movimento. Nunca: a raiz inteira, a pasta `Mirror` em si, `.mirror`, pastas ocultas ou de sistema, destinos sobrepostos (mesma pasta, uma dentro da outra, maiúsculas/minúsculas, NFC/NFD) ou caminhos com links. |
| D23 | Identidade da pasta de destino (`destinationStamp` = inode + data de criação) (1.0.5) | Fora de `Mirror/`, a pasta da associação pode ser apagada e recriada, ou substituída por outra, pelo usuário. Uma pasta diferente com arquivos **nunca** é espelhada por cima: o trabalho para, nada é alterado e o usuário decide ("Usar esta pasta mesmo assim", com todas as exclusões retidas para confirmação, ou "Alterar destino…"). Pasta nova com arquivos alheios nunca é adotada sem consentimento explícito. Verificado (1.0.5): o inode de uma pasta é estável entre montagens em APFS e exFAT e muda quando ela é recriada. |
| D24 | Área de controle fixa em `Mirror/.mirror` (1.0.5) | Marcador de identidade e temporários continuam na pasta `Mirror`, mesmo quando nenhuma cópia fica nela: identidade do dispositivo e `rename(2)` atômico (mesmo volume) inalterados. Migração da 1.0.4 é nula: os campos novos são opcionais, e associações antigas continuam em `Mirror/<nome>` sem mover, renomear ou recopiar nada. |
| D25 | Mudança de destino preserva a cópia antiga (1.0.5) | A associação antiga é suspensa, o novo caminho validado, e a cópia anterior nunca é movida nem apagada: apenas deixa de ser atualizada. Em APFS, a cópia anterior pode ser reaproveitada por `clonefile(2)` (sem gravar dados; clone em `.mirror/tmp`, depois `renameatx_np(RENAME_EXCL)`), e a passada completa seguinte reconcilia. Em exFAT/FAT a nova cópia vem do Mac. |
| D26 | Associações autorizadas por dispositivo (1.0.6) | Conectar um dispositivo não autoriza nada. Escolhê-lo autoriza só o dispositivo. Cada pasta precisa ser autorizada nele, com a escolha do destino (`awaitingAuthorization`). O marcador de cada dispositivo guarda as associações autorizadas nele, e voltar a um dispositivo restaura os destinos que ele registra para esta configuração (pelo `id` da pasta). Pasta não autorizada não é agendada, não é registrada no marcador e não tem destino exibido. |
| D27 | Espelho direto na raiz, opcional e restrito (1.2.0) | Modo escolhido explicitamente por associação, uma por dispositivo, sem outras associações ativas nele. A autorização cobre só os itens de primeiro nível **criados** pelo Mirror, registrados na área de controle com nome e identidade (inode + criação + tipo); uma pasta criada delimita sua subárvore. Itens preexistentes, nomes reservados, links e itens substituídos ficam pendentes e nunca são adotados nem apagados. Cada instalação na raiz é registrada antes (operação pendente durável) e usa `RENAME_EXCL`, de modo que uma interrupção é reconhecida pela identidade e um arquivo surgido durante a cópia nunca é substituído. Registro corrompido ou perdido nunca amplia a autorização. Limite: não protege contra alterações adversariais simultâneas entre duas chamadas do sistema. |
| D28 | Pasta em alteração contínua não é sincronizada enquanto muda; conferida a cada 30 min (1.5.0, revista na 1.6.2) | Um build, uma exportação ou um app regravando muitos arquivos geravam uma sincronização a cada 2–10 s, o dia inteiro. `ChurnMonitor` conta os eventos do FSEvents por pasta em fatias de 1 min: com eventos em ≥ 6 dos últimos 10 min e ≥ 300 eventos na janela, a pasta passa a **alteração contínua**. Nesse estado, sincronizações por evento, novas tentativas, passadas completas e verificações dela esperam. A cada 30 min a pasta é conferida: parada há ≥ 5 min, o estado termina e tudo roda; ainda mudando, nada é feito até a conferência seguinte. **Revisão 1.6.2:** a 1.5.0 encerrava o estado após 2 min de calma e forçava uma sincronização a cada hora. Numa pasta real com builds (`node_modules`, `.next`, `.git`), isso deu 269 sincronizações num dia e conferências de 30–40 min (35–38 mil itens) emendadas, que nunca alcançavam a pasta; pausas curtas entre builds também faziam o estado entrar e sair dezenas de vezes. Consequência aceita: uma pasta que nunca para não é sincronizada até parar ou até o usuário pedir. **Sincronizar** do usuário passa na frente uma vez. Pasta ainda na primeira cópia nunca é segurada. Nada é descartado: os escopos ficam na fila, e adiar nunca vira exclusão nem ausência de arquivos (§1). O monitor de saúde e a declaração de atividade (App Nap) ignoram o trabalho segurado; o temporizador do agendador acorda na hora certa. Automático, sem ajuste nem pergunta ao usuário. |
| D29 | Formato que desperdiça espaço: avisar e orientar, nunca formatar (1.6.1) | Em exFAT/FAT com blocos grandes (128 KB num SSD de 512 GB), cada arquivo ocupa um bloco inteiro: num caso real, 77 GB de arquivos pequenos ocupavam 231 GB. Formatar pelo app foi rejeitado: apagaria o volume inteiro, inclusive o que não é do Mirror (contra D22), exigiria desmontar e privilégios de administrador, e o Utilitário de Disco já faz isso com as confirmações certas. O motor só informa o tamanho do bloco (`VolumeInfo.allocationUnit`, de `statfs`); a regra fica em `Presentation.spaceAdvice`, a partir das estimativas da última passada completa (sem varredura): aviso com bloco ≥ 32 KB, economia estimada em APFS ≥ 1 GB e espaço ocupado ≥ 1,25 × a estimativa em APFS. A interface só mostra o passo a passo e abre o Utilitário de Disco. |

## 8. Estrutura no dispositivo

```
/Volumes/<SSD>/
├── Mirror/
│   ├── .mirror/                 ← área de controle (sempre aqui, oculta no Finder)
│   │   ├── volume.json          ← token de identidade + associações autorizadas e seus destinos
│   │   ├── root-<id>.json       ← só no modo raiz direta: itens de primeiro nível criados (D27)
│   │   └── tmp/                 ← transferências em andamento
│   └── Documentos/              ← espelho de ~/Documents em "Outros locais › Dentro da pasta Mirror"
├── Fotos/                       ← espelho de ~/Pictures numa pasta nova (opção recomendada)
├── Backup Mac/Projetos/         ← espelho numa pasta existente escolhida pelo usuário (D22)
└── (todo o resto)               ← nunca lido para exclusão, alterado nem removido
```
O app escreve somente dentro das pastas das associações e em `Mirror/.mirror` (no modo raiz direta,
também nos itens de primeiro nível que ele criou). Criar a pasta de uma associação acrescenta uma entrada
à pasta-mãe, que já precisa existir: pastas intermediárias nunca são criadas. Detalhes de cada arquivo em
[DATA_MODEL.md](DATA_MODEL.md); regras de proteção em [SECURITY.md](SECURITY.md).

## 9. Documentos relacionados

| Documento | Conteúdo |
|---|---|
| [SYNC_ENGINE.md](SYNC_ENGINE.md) | Escopos, planejamento, cópia segura, exclusões adiadas |
| [SECURITY.md](SECURITY.md) | Proteção da origem e do dispositivo, identidade, modo raiz, ejeção |
| [RELIABILITY.md](RELIABILITY.md) | Falhas, novas tentativas, desconexão, ciclo de vida, monitor de saúde |
| [DATA_MODEL.md](DATA_MODEL.md) | Configuração, marcador, preferências e banco local |
| [REQUIREMENTS.md](REQUIREMENTS.md) | Cada requisito, onde é atendido e como é verificado |
| [../development/DEVELOPMENT.md](../development/DEVELOPMENT.md) | Organização do código e regras de programação |
