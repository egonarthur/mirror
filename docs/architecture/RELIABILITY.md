# Confiabilidade operacional

## Classificação de falhas

| Classe | Exemplos (errno) | Escopo | Ação |
|---|---|---|---|
| `sourceVanished` | ENOENT na origem | arquivo | Não é erro: re-planejar. |
| `busy` | arquivo modificado < 2 s; tamanho, data, `ctime` ou inode mudaram durante a cópia | arquivo | Nunca instalado sem estabilidade; a cópia anterior fica. Salvo há < 2 s (nada lido): nova tentativa no instante em que completa 2 s sem mudar, sem intervalo crescente (1.0.3). Mudou durante a cópia: 3 s, 5 s, 10 s, 30 s, 1 min, 5 min, 10 min, depois a cada 30 min. Arquivos ≥ 8 MiB não são relidos a cada evento antes do horário da próxima tentativa. A pasta mostra "Aguardando o arquivo terminar de ser salvo" (não "sincronizado"). Após 6 h: "Atenção", com explicação (arquivo aberto em outro aplicativo; cópia anterior preservada). |
| `transient` | EAGAIN, EBUSY, EINTR, ETIMEDOUT, EDEADLK | arquivo | Backoff 5 s → 30 s → 2 min → 10 min → 30 min → 1 h (teto). Após 8 tentativas: aparece como "Atenção", continua a cada 1 h. |
| `sourcePermission` | EACCES/EPERM na origem | arquivo/subárvore | Pendência "sem permissão"; reavaliada a cada reconciliação. |
| `sourceUnavailable` | raiz ausente/ilegível | pasta | Pasta suspensa, sem exclusões; reavaliada em eventos e a cada 5 min. |
| `incompatible` | EINVAL/EILSEQ/ENAMETOOLONG/EFBIG no destino, > 4 GiB em FAT | arquivo | Permanente: sem retry até o item mudar; "Atenção". |
| `ioError` | EIO | arquivo | Tratado como transitório 3×; depois "Atenção" (possível falha de hardware). |
| `destinationFull` | ENOSPC, EDQUOT | global | Job interrompido; "Dispositivo sem espaço"; reavalia ao liberar espaço (checagem a cada 5 min) ou ação do usuário. |
| `destinationLost` | ENXIO, ENODEV, ou volume desmontado | global | Suspende; aguarda montagem. Sem mensagem de erro. |
| `destinationReadOnly` | EROFS | global | "Atenção". |
| `identity` | UUID/token divergente | global | Crítico. Nenhuma operação. |

Uma falha de arquivo **nunca** interrompe o job; falhas globais interrompem **só** o job atual e as
operações que dependem do destino.

## Pendências (issues)

Tabela SQLite `issues` (pasta, caminho relativo) com classe, mensagem, tentativas, próxima tentativa.
Sobrevive a reinicializações. Resolvida automaticamente quando a operação do caminho tem sucesso
ou quando o item deixa de existir na origem. Notificação só quando um item entra em "Atenção"
(uma vez por item, agregada).

## Persistência e recuperação

- Ao iniciar, despertar, reconectar o destino, mudar configuração ou recuperar de falha global:
  **reconciliação completa** de todas as pastas antes de exibir "Tudo sincronizado".
- "Tudo sincronizado" exige: nenhuma reconciliação completa pendente, nenhum escopo sujo, nenhum
  job ativo, nenhuma pendência.
- Temporários órfãos removidos ao reconhecer o dispositivo e em toda passada completa. Operações são
  idempotentes, então um job interrompido no meio é simplesmente refeito.
- Banco de dados local ilegível ou reprovado em `PRAGMA quick_check`: preservado à parte
  (`mirror.unreadable-<data>.sqlite`) e recriado; aviso na Visão geral. O banco não guarda nada de que a
  segurança dependa: configuração, mapeamento origem → destino e identidade do dispositivo estão em
  `config.json` e no marcador; pendências são recalculadas pela reconciliação completa da inicialização; a
  barreira de exclusões calcula o tamanho do espelho a partir do próprio espelho (C-05). Com o banco
  recriado, nenhuma pasta é anunciada como "primeira cópia".
- `config.json` ilegível: movido para `config.unreadable-<data>.json` (nunca sobrescreve o `.bak` bom) e a
  cópia de segurança anterior é usada. Como ela pode estar uma alteração atrás, as pastas entram em
  **revisão**: cópias continuam; qualquer exclusão aguarda confirmação até (a) uma reconciliação completa
  terminar sem nenhuma exclusão necessária ou (b) o usuário confirmar. A revisão fica gravada em
  `foldersUnderReview` e sobrevive a reinícios. Sem backup legível: configuração vazia, nada acontece até
  o usuário configurar de novo (o fluxo de reutilização pede consentimento).
- Quando a gravação da configuração falha, o Mirror exibe um aviso e registra o erro. Autorizações,
  mudança de destino, retomada e alterações de regras só entram em vigor após a gravação. Pausar ou
  interromper o monitoramento tem efeito imediato. Nesse caso o serviço tenta gravar de novo a cada
  verificação de saúde. Se o processo encerrar antes do sucesso, o último arquivo salvo continua valendo.
- O estado em memória (escopos sujos) é descartável: a reconciliação completa na inicialização o
  reconstrói a partir do disco.

## Pasta em alteração contínua (1.5.0, revista na 1.6.2, D28)

`ChurnMonitor` conta os eventos do FSEvents por pasta em fatias de 1 min. Com eventos em ≥ 6 dos últimos
10 min e ≥ 300 eventos na janela, a pasta entra em **alteração contínua**:

- sincronizações por evento, novas tentativas, passadas completas e verificações dela esperam;
- a cada 30 min a pasta é conferida: parada há ≥ 5 min, o estado termina e tudo roda; ainda mudando,
  nada é feito e a próxima conferência fica 30 min depois (1.6.2: não há mais sincronização forçada a
  cada hora nem saída do estado após 2 min de calma entre conferências);
- a Visão geral mostra um aviso com o horário da próxima conferência, também quando outra pasta está
  sincronizando;
- **Sincronizar** do usuário passa na frente uma vez; a primeira cópia de uma pasta nunca espera;
- nada é descartado: os escopos ficam na fila e adiar nunca vira exclusão;
- o monitor de saúde e a declaração de atividade (App Nap) ignoram o trabalho segurado, e o agendador
  acorda na hora certa;
- o histórico registra o início e o fim; o log técnico usa a categoria `churn`, inclusive para cada
  conferência que encontra a pasta ainda mudando.

## Desconexão do destino

**Ejeção normal (1.2.2, D20).** O Disk Arbitration consulta o Mirror antes de desmontar o destino pronto. Na fila de controle, o serviço exige pausa global e ausência de operações em curso, inclusive operações que ainda não retornaram após um timeout. Se algum requisito não for atendido, o macOS recebe a recusa e o Mirror mostra como prosseguir. Após aprovar, o serviço libera o destino e registra **Dispositivo ejetado**. Se a desmontagem não ocorrer, o destino é revalidado após 15 s. A pausa global permanece após reconectar.

**Remoção física ou desmontagem forçada** → a operação em andamento falha. O temporário fica em
`.mirror/tmp` e é apagado no início da próxima reconciliação completa. Nada é instalado sem confirmação
de gravação. O estado passa a "Dispositivo desconectado" (nova validação com espera crescente,
10 s → 10 min).
`didUnmount` → estado "Aguardando dispositivo". Eventos da origem continuam
acumulando escopos sujos (limitados: acima de 5.000 escopos, a pasta vira "reconciliação completa").
`didMount` → valida identidade → reconciliação completa → "Sincronização retomada".

O estado do dispositivo **não depende só de notificações do sistema**: o monitor de saúde revalida o
dispositivo a cada 60 s enquanto ele não está pronto (montagem não notificada, marcador
momentaneamente ilegível) e, quando pronto, confirma que a raiz do espelho continua acessível.

## Disco que não responde (1.0.2)

Toda leitura ou gravação de dispositivo pedida pela fila de controle (enumerar volumes, validar o
destino, ler/gravar o marcador, conferir a raiz, espaço livre) passa pelo **portão de dispositivo**
(`DeviceGate`): uma fila serial própria, espera máxima de 30 s. Se a chamada não voltar nesse prazo:
- o estado passa a "Um disco conectado ao Mac não está respondendo" (atenção, uma notificação);
- o trabalho em andamento é cancelado; nada é gravado ou excluído;
- enquanto a chamada continuar presa, novas chamadas falham na hora — nenhuma thread nova é criada;
- eventos, comandos, monitor de saúde e encerramento continuam funcionando;
- quando a chamada retorna, o dispositivo é revalidado sozinho ("voltou a responder").

Uma chamada presa no núcleo do sistema não pode ser interrompida: no máximo **uma** thread do portão e
**um** worker abandonado ficam presos ao mesmo tempo. Se um segundo trabalho travar enquanto o primeiro
ainda não voltou, o Mirror não cria outro worker: mostra o mesmo estado e espera.

## Ciclo de vida do aplicativo (1.0.2)

Aplicativo convencional (decisão D16): nenhum agente, daemon, processo auxiliar ou supervisor.

| Situação | Comportamento |
|---|---|
| Abrir | Serviço inicia; reconciliação completa de todas as pastas. |
| Fechar a janela | Continua na barra de menus, sem ícone no Dock; sincronização normal. |
| Minimizar / ocultar | Sem efeito sobre o serviço. |
| Janela fechada por muito tempo | Durante um trabalho **e enquanto houver alterações ou novas tentativas prestes a vencer** (1.0.3), uma atividade declarada ao sistema impede o App Nap (o repouso ocioso do Mac continua permitido); sem nada pendente, o app pode ser reduzido como qualquer app em segundo plano. Sem janela visível, a interface não é atualizada periodicamente (O-1). |
| `Cmd+Q` / "Encerrar o Mirror" | Pede confirmação (com pastas configuradas) e encerra. |
| Monitor de Atividade "Encerrar", Dock, script | Encerra sem perguntar (pedido explícito de outro processo). |
| Encerramento, logout, desligar | `stop()` cancela o trabalho (a cópia anterior de um arquivo é sempre preservada), espera no máximo ~8 s e grava o histórico. |
| Forçar encerramento / falha | O processo termina; nada o reabre. Na próxima abertura: temporários removidos na primeira passada completa, reconciliação completa, verificação de integridade retomada do ponto gravado. |
| Iniciar na sessão | Só por `SMAppService.mainApp` (Ajustes do Sistema → Itens de Início); inicia oculto. |
| Processos | Um único processo; nenhum filho. Encerrado o app, nada continua rodando. |

## Repouso

`willSleep` → cancela o job (temporário descartado; nada parcial vira definitivo).
`didWake` → aguarda 5 s → revalida destino → reconciliação completa.

## Monitor de saúde (watchdog brando)

A cada 30 s, na fila de controle:
| Verificação | Critério | Ação |
|---|---|---|
| Job sem progresso | nenhum byte/arquivo/diretório processado por 10 min | Cancela; se o worker não responder em 2 min, abandona a geração (worker antigo é ignorado por *generation token*) e cria novo worker; revalida o destino; log técnico. **No máximo um worker abandonado**: se outro já está preso, não cria thread nova (estado "disco não responde"). |
| Fila estagnada | trabalho pendente, destino pronto, worker ocioso > 60 s | Re-dispara o agendador. |
| FSEvents | fluxo não está ativo | Recria e agenda reconciliação completa. Reconciliação periódica cobre eventos perdidos. |
| Dispositivo | não pronto há ≥ 60 s / raiz inacessível | Revalida (sem depender de notificação), pelo portão de dispositivo. |
| Disco preso | chamada de dispositivo sem retorno em 30 s | Estado "disco não responde"; revalida sozinho quando ela retorna. |
| Interface | nenhum estado recebido do serviço por 3 min (relógio que não corre em repouso) | Mostra "O Mirror não está respondendo" em vez do último estado. |
| Divergência persistente | mesmo caminho falhando em 3 reconciliações | Escala para "Atenção". |

Progresso conta bytes do `fcopyfile`: uma cópia longa de arquivo grande nunca é considerada travada.

## Reconciliação periódica

Padrão a cada 1 h (Ajustes: 15 min, 30 min, 1 h, 6 h, 24 h). Só metadados (`lstat`), qualidade de
serviço `utility`.

**Detecção dirigida (1.0.2, APFS/HFS+ nos dois lados):** um arquivo com tamanho e data iguais, mas cujo
`ctime` na origem é posterior ao da cópia no dispositivo, pode ter sido reescrito preservando a data. Só
esses têm o conteúdo comparado (SHA-256); iguais, a cópia é carimbada (o `ctime` avança, sem mudar a data) e
não volta a ser comparada; diferentes, são recopiados. Até 2.000 arquivos / 4 GiB por trabalho; o restante
fica para a passada seguinte. `ctime` no futuro é ignorado. Em exFAT/FAT32 fica desligada.

**Verificação de integridade** (SHA-256 de origem e destino): **por pasta**, quando a última verificação
daquela pasta tem mais de 7 dias (ou manual), só com o app ocioso. Uma pasta que não pode ser verificada
agora (origem indisponível, exclusões aguardando confirmação, pausada) não atrasa as outras. A verificação:
- percorre em ordem determinística e guarda o **caminho** do último arquivo verificado no banco a cada
  30 s e a cada interrupção: retoma depois de reinícios do app ou do Mac, sem pular nem repetir arquivos
  quando outros são incluídos ou removidos;
- cede a vez à sincronização **ao fim do arquivo atual** quando há eventos (um arquivo enorme é sempre
  terminado); pausa, repouso, desconexão e encerramento interrompem na hora;
- quando a recópia de uma divergência falha, marca a cópia com a data 01/01/1980: a sincronização comum a vê
  como diferente e a recopia com as novas tentativas normais, registrando "sincronizado" só quando a cópia
  acontece;
- retoma de onde parou quando é interrompida (alterações nas pastas, repouso, desconexão);
- conta como divergência uma cópia **ilegível** no dispositivo e a refaz;
- não conta como conferido o que não pôde ler, e informa separadamente substituídas, pendentes e não
  verificadas;
- diante de falha do dispositivo, encerra a rodada e passa pela revalidação com espera progressiva
  (nunca se reinicia em laço).
