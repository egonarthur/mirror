# Auditoria independente — homologação (versão 1.0.0 → 1.0.1)

Data: 2026-12-09. Leitura integral de `sources/mirror-core` e dos pontos de `sources/mirror` que tocam o
serviço, assumindo código de terceiros: os 57 testes existentes **não** foram tomados como prova de
correção. Cada achado traz cenário concreto, impacto e decisão. A ausência de achados numa área não
prova ausência de defeitos.

Classificação: **Crítico** (perda/alteração de dados do usuário provável) · **Alto** (perda possível em
condição plausível, falha silenciosa ou parada sem recuperação) · **Médio** (degradação, falso estado
ou risco com condição rara) · **Baixo** · **Oportunidade**.

## Resumo

| Criticidade | Quantidade |
|---|---|
| Crítico | 0 encontrados |
| Alto | 5 |
| Médio | 13 (A-26 encontrado pela simulação adversarial) |
| Baixo | 12 |
| Oportunidade | 4 |

Nenhum achado permite escrita, exclusão ou alteração de permissões **na origem**: toda abertura da origem é
`O_RDONLY` e nenhuma rotina de escrita recebe caminho da origem (verificado novamente).

## Alto

**A-01 · A confirmação de gravação podia falhar sem impedir a substituição.**
`DestinationOps.copyFile` chamava `F_BARRIERFSYNC` e, se falhasse, `fsync` — ignorando o resultado de
ambos. Num erro de E/S do dispositivo durante a confirmação (cabo com mau contato, mídia com defeito), o
temporário era instalado com `rename` e a atividade registrava "copiado", sem garantia de que os dados
estavam gravados. *Correção:* resultado verificado; sem confirmação, nada é instalado e a falha vira
pendência (`ioError`).

**A-02 · Outro dispositivo podia herdar o identificador do anterior.**
A guarda compara `st_dev` e caminho. `st_dev` deriva do nó do disco (`diskN`), que o macOS reaproveita:
removendo o dispositivo A e conectando B sob o mesmo nome de volume, B pode receber o mesmo `st_dev` e o
mesmo ponto de montagem. Se a notificação de desmontagem se perdesse (por exemplo, troca durante o
repouso) e B tivesse uma pasta `Mirror` na raiz, um trabalho já autorizado poderia gravar e **excluir**
itens em B. *Correção:* o token do marcador (`.mirror/volume.json`) é conferido no início de cada
trabalho, antes da fase de exclusões e antes de reparos da verificação de integridade.

**A-03 · Dispositivo preso em "desconectado" ou "problema" sem novo evento do sistema.**
A revalidação dependia de notificações de montagem/repouso. Uma leitura transitória do marcador falhando
logo após a montagem deixava o estado "identidade incerta" até a próxima montagem; uma notificação de
montagem perdida deixava "Aguardando dispositivo" com o dispositivo conectado. O app parecia normal e não
sincronizava. *Correção:* o monitor de saúde revalida o dispositivo a cada 60 s quando ele não está
pronto e confirma, quando pronto, que a raiz continua viva.

**A-04 · Verificação de integridade em laço contínuo.**
Uma falha não relacionada a cancelamento (por exemplo, a pasta `Mirror` apagada no dispositivo durante a
verificação) marcava o resultado como "cancelado"; a pasta permanecia na fila e o agendador recomeçava a
verificação imediatamente, para sempre: CPU alta e crescimento do log técnico. *Correção:* falhas de
dispositivo encerram a rodada e passam pelo tratamento global (revalidação com espera progressiva).

**A-05 · A verificação de integridade podia afirmar o que não verificou.**
(1) Um arquivo **ilegível no dispositivo** (sintoma típico de mídia danificada) era contado como
"conferido" e a mensagem final dizia "nenhuma divergência". (2) Uma divergência cujo reparo falhava era
anunciada como "corrigida". (3) Pastas que não puderam ser listadas eram omitidas sem menção.
*Correção:* cópia ilegível = divergência (é recopiada); a mensagem informa corrigidas, pendentes e itens
não verificados separadamente.

## Médio

**A-06 · Registro falso de "sincronizado".** Pendências de arquivos dentro de uma subpasta que depois se
tornou ilegível eram removidas ao fim de uma passada completa e registradas como "foi sincronizado".
*Correção:* pendências sob áreas não lidas são mantidas.

**A-07 · Arquivos alterados continuamente nunca eram copiados.** Logs e bancos de dados abertos são
modificados a cada poucos segundos; a regra "aguardar 2 s sem alterações" nunca era satisfeita e, após
30 min, o usuário era chamado para algo que não pode resolver. *Correção:* após 3 tentativas, copia-se
desde que o arquivo não mude **durante** a cópia (a verificação existente de tamanho, data e inode antes
e depois continua obrigatória).
> **Substituída na 1.0.2 (AUDIT-3 C-03):** a cópia "sem estabilidade" podia instalar um estado
> intermediário de um arquivo reescrito com data restaurada. O arquivo agora fica pendente, com a cópia
> anterior preservada e novas tentativas espaçadas.

**A-08 · Movimentação de arquivo grande decidida só por tamanho e data.** Dois arquivos grandes diferentes
com o mesmo tamanho e a mesma data em nanossegundos (ex.: partes extraídas de um mesmo arquivo compactado)
podiam ser confundidos, deixando no espelho o conteúdo de outro arquivo até a verificação semanal.
*Correção:* antes de mover, o conteúdo é comparado por SHA-256; diferente → cópia normal.

**A-09 · Exclusão de árvores grandes sem sinal de vida.** A remoção recursiva não informava progresso
nem verificava cancelamento. Uma pasta com centenas de milhares de arquivos num dispositivo lento podia
ser tomada por travamento (10 min), levando ao abandono do trabalho e a dois trabalhos simultâneos no
destino. *Correção:* progresso e cancelamento a cada item, também na contagem de impacto.

**A-10 · Verificação de integridade podia nunca terminar.** O hash da cópia no dispositivo não informava
progresso (arquivos de dezenas de GB em USB lento → "travado" → cancelado → recomeça). Além disso, cada
alteração em pastas monitoradas reiniciava a verificação do zero. *Correção:* progresso nos dois hashes e
retomada a partir do ponto em que parou.

**A-11 · Confirmação de gravação mais fraca em exFAT/FAT32.** Medido: `F_BARRIERFSYNC` retorna sucesso em
imagens APFS, HFS+, exFAT e FAT32, mas exFAT e FAT32 não têm *journaling* e a barreira não garante ordem
entre dados e o `rename`. *Correção:* nesses formatos usa-se `F_FULLFSYNC` (descarga completa do cache do
dispositivo) antes do `rename`.

**A-12 · Ponto de montagem dentro da pasta de origem.** O conteúdo de outro volume montado dentro de uma
pasta espelhada era copiado; ao desmontá-lo, a pasta aparecia vazia e as cópias eram excluídas (sujeito
apenas à barreira de exclusões em massa). *Correção:* o motor não atravessa para outro volume; o item é
ignorado e uma cópia existente é preservada.

**A-13 · Banco de dados local corrompido impedia o app de iniciar.** *Correção:* o arquivo é preservado
ao lado (`mirror.unreadable-<data>.sqlite`), um novo é criado e o aviso aparece na Visão geral. O
espelhamento não depende do histórico.

**A-14 · Interface podia exibir indefinidamente o último estado se o serviço travasse.** A fila de
controle executa pequenas operações no dispositivo (marcador, temporários). Um dispositivo travado no nível
do driver pode bloqueá-la; a interface continuaria mostrando "Sincronizado". *Correção:* o serviço publica
um sinal de vida a cada 30 s; sem sinal por 3 min, a interface mostra "O Mirror não está respondendo".
Ajustes deixam de chamar o serviço de forma síncrona. *Remanescente:* ver O-3.

**A-15 · Enumeração de volumes consultava volumes de rede.** Atributos eram lidos de todos os volumes,
inclusive compartilhamentos de rede, que podem demorar minutos quando o servidor some. *Correção:*
volumes não locais são descartados por `getfsstat(MNT_NOWAIT)` antes de qualquer consulta.

**A-16 · Encerramento inesperado não reabre o app.** Se o processo terminar por falha, nada o reabre até
o próximo login. Reabertura automática exige registrar um agente do `launchd` (`KeepAlive`), o que
instala um componente no sistema. **Não implementado** — decisão do usuário (ver relatório final).
> **Reclassificado na 1.0.2:** decisão de produto definitiva, não deficiência técnica pendente (D16).
> O Mirror é um aplicativo convencional: sem agente, daemon ou supervisor; encerramento explícito é
> definitivo; a próxima abertura reconcilia com segurança.

**A-26 · (encontrado pela simulação adversarial) O motor não aplicava as exclusões a um escopo que
apontava para dentro de uma área excluída.** `processScope` criava os ancestrais e copiava o conteúdo de,
por exemplo, `projeto/cache/…` quando recebia esse escopo diretamente. No app o serviço já descartava
eventos dentro de áreas excluídas, então o defeito não era alcançável pelo fluxo normal; mas o motor não
pode depender disso. *Correção:* o próprio motor ignora escopos dentro de áreas excluídas.

**A-30 · Renomeação de pasta deduzida de uma assinatura sem arquivos.** A detecção de pasta renomeada
compara o conteúdo direto das pastas, e subpastas contam só pelo nome. Duas pastas **sem relação**
cujo conteúdo direto é apenas uma subpasta de mesmo nome (ex.: `ação/z` some e `Projetos/z` aparece)
eram pareadas: o espelho movia a pasta antiga para o novo nome. A reconciliação recursiva logo em seguida,
no mesmo trabalho, corrige o conteúdo; mas, se ela for interrompida ou falhar num arquivo, o espelho fica
até a próxima tentativa com o conteúdo de outro arquivo naquele caminho. Confirmado por teste (sem a
correção, o par é feito). *Correção:* a correspondência exige ao menos um arquivo com tamanho e data
iguais. *Nota de transparência:* foi investigado a partir de uma falha da simulação que, depois, se mostrou
uma lacuna do modelo do teste (versões anteriores de um arquivo renomeado com a pasta); o modelo foi
corrigido e o defeito do motor permanece real e corrigido.

## Baixo

- **A-17** FAT32 grava hora local: na mudança de horário de verão todas as datas parecem deslocadas 1 h e
  tudo seria recopiado. *Correção:* em FAT32, diferença de exatamente 1 h (± granularidade) com mesmo
  tamanho é tratada como igual.
- **A-18** Restauração de datas de pastas não passava pela guarda (componente intermediário trocado por
  link poderia alterar a data de um item fora do espelho). *Correção:* verificação antes de alterar.
- **A-19** Item já ausente ao excluir (apagado manualmente no dispositivo) virava pendência. *Correção:*
  ausência = exclusão concluída.
- **A-20** Raiz do espelho sumindo no início do trabalho era registrada como "erro inesperado".
  *Correção:* classificada como dispositivo indisponível.
- **A-21** Falhas ao salvar a configuração eram ignoradas. *Correção:* registradas no log técnico e na
  atividade.
- **A-22** Evento numa pasta que contém várias pastas monitoradas marcava só a primeira. *Correção:* todas.
- **A-23** O histórico é gravado em lotes de até 0,5 s; num encerramento abrupto, operações já feitas
  podem ficar sem registro (nunca o contrário). Documentado.
- **A-24** Um trabalho abandonado pelo monitor pode concluir a operação em andamento enquanto o novo
  começa. Mitigado por A-09 (o abandono passa a ser raro). Documentado.
- **A-25** Um clone bloco a bloco do dispositivo (mesmo UUID e marcador) é reconhecido como o mesmo
  dispositivo. Inerente à identificação offline. Documentado.

- **A-27** O aviso de inicialização (configuração ilegível restaurada do backup) era guardado mas não
  aparecia na interface. *Correção:* exibido na Visão geral.
- **A-28** Temporários órfãos só eram removidos ao reconhecer o dispositivo. *Correção:* também em toda
  passada completa.

- **A-29** Com "Abrir ao iniciar a sessão" ativo, encerrar a sessão e entrar de novo **sem reiniciar** abria a
  janela principal: a detecção considerava só o tempo desde o boot. *Correção:* usa o indicador do
  sistema de "aberto como item de início" quando presente e, como alternativa, o horário do login do
  usuário (`utmpx`). Não verificável sem encerrar a sessão — coberto por M5.

## Oportunidades (documentadas, não implementadas)

- **O-1** Durante cópias, o estado da interface é reconstruído 4×/s com consultas ao banco e `statfs`.
  Reduzir para 1×/s quando a janela está fechada economizaria CPU. Sem impacto na integridade.
  **Feita na 1.0.3:** sem nenhuma janela visível, a atualização periódica é suspensa (ver CHANGELOG e PERFORMANCE).
- **O-2** Durabilidade em lote (uma descarga a cada N arquivos) multiplicaria a velocidade com arquivos
  pequenos, mas reabre a janela de "arquivo com nome e tamanho corretos e conteúdo não gravado".
  **Rejeitada.**
- **O-3** Mover toda E/S de dispositivo da fila de controle para uma fila própria eliminaria a causa de
  A-14. Mudança arquitetural; não feita nesta etapa. **Resolvida na 1.0.2** de forma mínima: portão de
  dispositivo com espera limitada (AUDIT-3 C-01, D17).
- **O-4** Reabertura automática após falha (A-16). **Descartada na 1.0.2** — contraria a decisão D16.

## O que foi verificado e não apresentou defeito

Escrita somente em `<volume>/Mirror` (guarda + remoção relativa a descritor com `O_NOFOLLOW`); listagem
incompleta nunca gera exclusão; raiz de origem ausente/substituída/ilegível não gera exclusão; barreira de
exclusões em massa também para pastas substituídas por arquivos; arquivos *dataless* (inclusive pastas)
preservados e nunca baixados; normalização Unicode (NFC/NFD) e colisões de maiúsculas; temporários sempre
em `.mirror/tmp` e removidos na reconexão; reconciliação completa na abertura, ao reconectar, ao acordar,
após eventos perdidos (`MustScanSubDirs`/`Dropped`) e periodicamente (5 min–24 h, sem opção "nunca");
nova tentativa com espera limitada para todas as classes de falha temporária; resultado de trabalho
abandonado é descartado por geração.
