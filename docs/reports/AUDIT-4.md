# Auditoria 4 — disponibilidade do dispositivo, distribuição e consolidação (1.0.4)

Data: 2026-12-10. Escopo: requisitos de ejeção, desconexão, desligamento, queda de energia, repouso,
reconexão após uso externo, distinção entre ausência e exclusão, estados da interface, distribuição
em DMG, atualização e isolamento dos testes.

Método:
- leitura do código atual;
- dois experimentos em imagens de disco descartáveis (`hdiutil`);
- suíte completa de regressão.

Nada foi testado com hardware físico, desligamento real, repouso real ou o SSD pessoal do desenvolvedor.

**Princípio registrado como regra permanente** (ARCHITECTURE §1, CLAUDE.md): *a indisponibilidade de
um dispositivo ou diretório jamais deve ser interpretada como ausência legítima de seus arquivos.*

---

## 1. Lacunas encontradas e corrigidas

### L-1 Ejeção com cópia em andamento podia falhar ("disco em uso") — **corrigida**

**Antes.**
- O app só percebia a ejeção pela notificação `NSWorkspace.willUnmount`. O Finder a envia já depois de
  pedir a ejeção; Utilitário de Disco, `diskutil` e outros apps não a enviam.
- O cancelamento era assíncrono. Enquanto a cópia mantinha o temporário aberto, o macOS recusava a
  desmontagem.
- Se o Finder conseguisse ejetar, a ejeção aparecia como "desconectado".

**Experimento (controle).** Imagem APFS, serviço real, substituição de um arquivo de 1 GB em
andamento, `diskutil unmount` sem força. Com o comportamento anterior, a desmontagem **falhou**
(status 1, volume ocupado) e a cópia seguiu até o fim.

**Correção.**
- O app registra uma **aprovação de desmontagem** no Disk Arbitration (`UnmountApproval`, D20). O
  sistema a consulta antes de qualquer ejeção não forçada, venha ela de onde vier.
- Para o destino, o serviço:
  1. para de agendar operações;
  2. cancela a cópia (o temporário é apagado; a versão anterior fica intacta);
  3. espera a fila de E/S ficar livre, por no máximo 5 s;
  4. **sempre aprova**;
  5. registra "… ejetado".
- Estado **Dispositivo ejetado**, sem notificação e sem erro.

**Resultado com a correção** (teste `ejectDuringLargeReplace`):
- a desmontagem foi concluída em 0,3 s;
- arquivo anterior idêntico byte a byte;
- nenhum temporário restante;
- histórico com "ejetado" e sem "desconectado";
- retomada automática e a versão nova espelhada após reconectar.

### L-2 Identidade não reconferida entre o início do trabalho e cada operação destrutiva — **corrigida**

**Antes.**
- O marcador (token) era conferido no início de cada trabalho (D12).
- Cada operação conferia `st_dev`, o caminho real e a pertença à raiz gerenciada.
- Mas o `st_dev` vem do nó de disco (`diskNsM`). Outro disco ligado na mesma porta logo após uma remoção
  pode receber o mesmo número e o mesmo caminho de montagem. Se tiver uma pasta `Mirror` de outra
  instalação, uma substituição ou exclusão já planejada poderia atingi-lo.
- É improvável, porque exige troca de disco durante um trabalho, o mesmo nome de volume e uma pasta
  `Mirror` alheia, mas era possível.

**Correção (D21).** O marcador é relido imediatamente antes de cada substituição (`rename` sobre uma
cópia existente), movimento e exclusão. Depois dessa conferência:
- o `rename` fica preso ao dispositivo verificado: um temporário em outro disco falha com `EXDEV`;
- a exclusão de diretórios usa descritores abertos nele.

**Custo:** uma leitura de arquivo pequeno por operação.

**Teste:** `identityCheckedBeforeDestructiveOps`. Mesmo caminho e mesmo `st_dev`, marcador de outra
instalação: substituição, exclusão e movimento recusados; trabalho inteiro abortado com
`destinationLost`; nada alterado.

### L-3 Mensagens de estado — **ajustadas**

- "Dispositivo ejetado" (título) com "A sincronização será retomada quando ele for reconectado."
- "Dispositivo desconectado" (título) com "… será retomada automaticamente quando ele for reconectado."
- Antes, ambos apareciam como "Aguardando dispositivo".

### L-4 Testes deixavam arquivos em `~/Library/Preferences` — **corrigido**

A correção da 1.0.3 (apagar o arquivo ao fim de cada teste) não bastava: o `cfprefsd` regravava o
arquivo depois. Foram encontrados 27 arquivos `mirror.tests.*.plist` vazios, criados pelas execuções de
hoje, e removidos. Agora as preferências de teste usam um caminho absoluto dentro da pasta temporária
do próprio teste, e nada é gravado em `~/Library/Preferences` (conferido antes e depois da suíte
completa).

## 2. Matriz dos requisitos

Legenda:
- **IT**: implementado e testado automaticamente;
- **I**: implementado, sem teste automático;
- **P**: parcial;
- **F**: depende de validação física (roteiro M1–M14);
- **L**: limitação inerente ao macOS ou ao hardware.

### 3.1 Ejeção voluntária
| Requisito | Estado | Evidência |
|---|---|---|
| Reconhecer o pedido quando o sistema informa | IT (1.0.4) | aprovação do Disk Arbitration; `ejectDuringLargeReplace` |
| Suspender o agendamento | IT | estado `disconnected` antes da aprovação |
| Cancelar a operação em andamento com segurança | IT | cópia cancelada, temporário removido, anterior intacta |
| Liberar o dispositivo; não impedir a ejeção | IT | desmontagem em 0,3 s; aprovação sempre concedida (no máximo 5 s de espera) |
| Não excluir nem alterar a estrutura | IT | conteúdo conferido após remontar |
| Registrar no histórico; estado de espera | IT | "… ejetado"; "Dispositivo ejetado" |
| Não tratar como erro | IT | sem pendências, sem notificação |
| Ejeção pelo Finder real | F | M2 |
| Ejeção forçada | L | não passa pela aprovação; tratada como desconexão (3.2) |

### 3.2 Desconexão física
| Requisito | Estado | Evidência |
|---|---|---|
| Identificar a indisponibilidade | IT | `apfsLifecycle`, `DiskChaosTests` (desmontagem forçada durante cópias) |
| Interromper novas operações; sem tentativas agressivas | IT | nova validação com espera crescente de 10 s a 10 min; verificação periódica a cada 60 s |
| Preservar cópias anteriores; nada parcial como concluído | IT | temporário + confirmação de gravação + `rename`; caos em imagens |
| Ausência não é exclusão | IT | ausência do destino aborta o trabalho; exclusões só vêm de listagem completa da origem |
| Não recriar o ponto de montagem no disco interno | IT | toda criação exige o diretório-pai existente no `st_dev` do dispositivo; `verifyRootAlive` rejeita `/Volumes/X` no disco do sistema |
| Nada destrutivo em caminho que deixou de ser do dispositivo | IT (reforçado na 1.0.4) | L-2 |
| Temporário de transferência interrompida tratado após reconectar | IT | removido no início de toda reconciliação completa |
| Cabo removido de verdade | F | M1 |

### 3.3 Desligamento normal
| Requisito | Estado | Evidência |
|---|---|---|
| Encerrar sem perguntar e sem atrasar | I | `kAEQuitReason` responde `terminateNow`; `stop()` espera no máximo 3 s pela fila de controle e 5 s pelo trabalhador |
| Cancelar operações; preservar cópias | IT | mesmo cancelamento da ejeção; `stop()` é coberto por testes de serviço |
| Persistir informações relevantes | I | histórico e log descarregados em `stop()`; a configuração já é gravada de forma atômica a cada mudança |
| Sem processos órfãos | I | processo único; M11 |
| Não depender só da notificação | IT | segurança por construção (3.4) |
| Desligar e reiniciar de verdade | F | M12 |

### 3.4 Queda de energia e encerramento inesperado
| Requisito | Estado | Evidência |
|---|---|---|
| Temporário; confirmação de gravação; substituição atômica | IT | D6, D13 (`F_FULLFSYNC` ou barreira); `FaultInjection` em confirmação e instalação |
| Estabilidade da origem; anterior preservada | IT | D18 |
| Recuperação e reconciliação na próxima abertura antes de "Tudo sincronizado" | IT | toda pasta começa como `needsFull`/não verificada; `relaunch` nos testes de serviço |
| Transferências incompletas identificadas | IT | temporários removidos na reconciliação completa; nada é instalado sem confirmação |
| Identidade validada ao abrir | IT | `validateDevice(launch)` |
| Não presumir conclusão anterior | IT | D5: o estado verdadeiro sempre vem do disco, não do banco |
| Queda real de energia | F | M4b |
| Dano ao sistema de arquivos do dispositivo | L | ver §4 |

### 3.5 Repouso
| Requisito | Estado | Evidência |
|---|---|---|
| Cancelar a cópia ao entrar em repouso | I | `willSleep` cancela o trabalho |
| Ao acordar: revalidar, reconciliar, retomar sozinho | I | `didWake` (5 s depois) revalida e marca reconciliação completa |
| Notificação de despertar perdida | I | o monitor de saúde retoma após 120 s |
| Repouso real | F | M3 |

### 3.6 Reconexão após uso externo
| Requisito | Estado | Evidência |
|---|---|---|
| Reconhecer o dispositivo autorizado e validar a identidade | IT | UUID + token (D8); nome e caminho não contam (`apfsLifecycle`, impostor com o mesmo nome) |
| Estrutura gerenciada ausente ou renomeada | IT | `markerMissing` pede confirmação antes de recriar |
| Mirror de outra instalação | IT | `foreignMirror`, nada alterado |
| Reconciliação segura; Mac como fonte; nada volta ao Mac | IT | reconciliação completa; nenhuma escrita na origem |
| Arquivos fora de `Mirror/` intocados | IT | guardas de raiz gerenciada |
| Alterações feitas no SSD dentro de `Mirror/` | IT | sobrescritas ou removidas pelo espelho; exclusões em massa retidas para confirmação. **Documentado no GUIA §9** |
| Uso real em outro computador | F | M13 |
| SSD formatado | L/P | é outro dispositivo (UUID novo): o app mostra "desconectado" até o usuário escolhê-lo de novo |

### 3.7 Ausência versus exclusão
| Situação | Tratamento | Exclusão no espelho? |
|---|---|---|
| Arquivo apagado na origem (listagem completa) | exclusão adiada, contada, barreira de exclusões em massa | sim, validada |
| Pasta de origem inacessível, desmontada ou substituída | `sourceUnavailable`, nova tentativa em 5 min | **não** |
| Subdiretório ilegível ou sem permissão | listagem incompleta → nenhuma exclusão daquele nível | **não** |
| Arquivo *dataless* (iCloud) | pendência informativa; cópia preservada | **não** |
| Destino ejetado | L-1 | **não** |
| Destino desconectado, sem energia ou desmontado | `destinationLost` → espera | **não** |
| Destino sem resposta | `DeviceGate`, "não está respondendo" | **não** |
| Falha de leitura ou de gravação | pendência com novas tentativas | **não** |
| Caminho de montagem alterado | identidade por UUID + token; caminho novo aceito | **não** |
| Dispositivo incorreto | `foreignMirror`, "desconectado" ou identidade incerta | **não** |

## 3. Condições de corrida: desconexão em cada etapa

Premissas: uma operação por vez no destino (fila `worker`); toda operação reconfere o diretório no
dispositivo (`st_dev` + `realpath`); operações destrutivas reconferem também o marcador (D21).

| Desconexão durante… | Efeito | Estado no dispositivo ao reconectar |
|---|---|---|
| criação do temporário | `open` falha (`ENXIO`/`ENOENT`) → `destinationLost` | nada criado ou temporário vazio em `.mirror/tmp`, removido na próxima reconciliação |
| transferência | `fcopyfile` falha → perda do destino | temporário parcial em `.mirror/tmp`, removido depois; arquivo final intocado |
| confirmação de gravação | `F_FULLFSYNC` falha → nada instalado (D13) | como acima |
| substituição (`rename`) | atômica no sistema de arquivos: ou já aconteceu ou não | versão anterior completa **ou** nova completa (APFS/HFS+); em exFAT/FAT, ver §4 |
| renomeação ou movimento | `rename` atômico; identidade conferida antes | nome antigo ou novo |
| exclusão de arquivo | `unlink` atômico | existe ou não existe; a reconciliação seguinte completa |
| exclusão de diretório | filhos removidos por descritor, um a um | diretório parcialmente esvaziado; a reconciliação seguinte termina a exclusão já decidida, ou recopia se a origem mudou |
| verificação de integridade | leitura falha; nada é escrito sem confirmação | inalterado |
| reconciliação (listagem) | listagem do destino falha → trabalho abortado; **nenhuma exclusão** é planejada a partir de listagem falha | inalterado |
| registro da operação concluída | o banco fica no Mac, não no dispositivo; mesmo que o registro se perca, o estado real é relido do disco (D5) | inalterado |

**Outro dispositivo montado no mesmo caminho em seguida:**
- criação ou instalação: o `rename` de um temporário de outro disco falha (`EXDEV`), e a identidade é
  reconferida antes;
- exclusão ou movimento: a identidade é reconferida imediatamente antes (L-2).

**Armazenamento interno:**
- nenhuma operação cria diretórios intermediários: o pai precisa existir no `st_dev` do dispositivo;
- `verifyRootAlive` rejeita um `/Volumes/X` que pertença ao disco do sistema.

**Aprovação de ejeção versus trabalho iniciado ao mesmo tempo.** O estado passa a `disconnected` na
fila `control` antes de a espera pelo trabalhador ser enfileirada. Um trabalho que tenha começado nesse
intervalo está na fila `worker` à frente da espera e já foi cancelado. Por isso nenhum trabalho novo
começa depois da aprovação.

## 4. Limitações (não eliminadas por software)

- **Remoção do cabo ou queda de energia durante uma gravação** pode danificar o sistema de arquivos
  do dispositivo. Em APFS e HFS+ o *journal* normalmente recupera a consistência. Em exFAT e FAT32,
  sem *journal*, pode haver entradas inconsistentes que exigem "Primeiros Socorros". Nenhum aplicativo
  impede isso por completo.
- **Hardware que confirma gravação sem gravar** (cache volátil sem proteção) pode perder dados já
  "confirmados" numa queda de energia. `F_FULLFSYNC` é o máximo que o macOS oferece.
- **Histórico local**: o banco usa WAL com `synchronous=NORMAL`. Numa queda de energia, as últimas
  linhas do histórico podem se perder, sem corrupção. O estado de sincronização não depende delas (D5).
- **Ejeção forçada** e remoção física não avisam o app: são tratadas como desconexão.
- **Remoção física**: o app não distingue cabo removido, disco sem energia e falha de porta. Todos
  aparecem como "Dispositivo desconectado". Um disco travado aparece como "Um disco conectado ao Mac
  não está respondendo".
- **Ejeção por `diskutil eject`** e pelo Utilitário de Disco passam pela aprovação (L-1). Só o caminho
  do Finder foi coberto também por `willUnmount`; nenhum foi testado com hardware físico.
- **Permissões após atualização** com assinatura *ad hoc*: ver BUILD.md › Assinatura estável.

## 5. Isolamento e conteúdo do app compilado

Conferido no `build/Mirror.app` 1.0.4 e no app dentro do DMG (mesmo CDHash):
- **Arquivos do bundle:** 4 (`Info.plist`, executável arm64, `AppIcon.icns`, `CodeResources`). Nenhum
  dado de teste, configuração de desenvolvimento ou temporário.
- **Dependências:** só bibliotecas do sistema (`/usr/lib`, `/System/Library/Frameworks`).
- **Ferramentas de desenvolvimento:** `--render-screens` e `MIRROR_TRACE` existem só em DEBUG e
  estão ausentes do executável (verificado por `strings`).
- **Injeção de falhas** (`FaultInjection`): o código existe no núcleo, mas o registro de falhas é
  `internal` e só testes (`@testable`) o chamam. No app, o custo é uma leitura atômica de "inativo" por
  operação. Nenhuma funcionalidade simulada.
- **Preferências reais:** nenhum teste usa `local.mirror.Mirror` nem `~/Library/Application
  Support/Mirror`.
  - Testes de motor usam diretórios temporários e um banco próprio por teste.
  - Testes de serviço usam imagens `hdiutil` descartáveis, um diretório de suporte temporário e
    preferências em arquivo dentro desse diretório.
- **Ações reais não executadas:** nenhuma desconexão, ejeção de disco real, repouso, reinício ou
  desligamento do Mac. O SSD pessoal do desenvolvedor não foi usado.
