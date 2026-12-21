# Mirror · Relatório de refatoração e desempenho

21 de dezembro de 2026 · macOS, Apple Silicon · Swift 6.3.1

## Resumo

O maior ganho ocorreu antes da cópia. Organizar 5.000 diretórios recursivos independentes levou
**15,07 ms**, ante **2.523,08 ms** no início desta etapa. Resolver um lote de 2.000 pendências
passou de **72,11 ms para 9,32 ms**. Essas medições isolam o processamento dos eventos e o SQLite.
O tempo de copiar o conteúdo também depende do volume, do sistema de arquivos e da carga do Mac.

O Mac continua definindo o estado desejado do espelho. A sincronização permanece unidirecional,
offline e com uma única fila de escrita no destino. O app continua aplicando exclusões observadas
na origem, respeitando as áreas autorizadas e a política de exclusões já existente. Foram mantidas
as verificações de identidade do dispositivo, as escritas atômicas e as proteções contra leituras
incompletas. Não há retenção de versões, lixeira nova, dependência externa ou migração de banco.

## Entrega por objetivo

| Objetivo | Mudança | Como conferir |
|---|---|---|
| 1. Eventos | O índice de caminhos consulta os ancestrais de cada diretório. O processamento do lote reaproveita as regras de exclusão por pasta. | [SyncJob](../../sources/mirror-core/sync-engine/SyncJob.swift) |
| 2. Consultas | A leitura do painel reúne estatísticas, estimativas e pendências. A fila do banco invalida o resultado quando ele muda. | [MirrorStore](../../sources/mirror-core/storage/MirrorStore.swift) |
| 3. Atualização visual | A interface evita atribuir estados idênticos. O progresso e os prazos continuam atuais. A barra limita suas animações contínuas a 30 quadros por segundo e respeita a opção de reduzir movimento. | [AppModel](../../sources/mirror/app/AppModel.swift) e [barra](../../sources/mirror/components/MetalProgressBar.swift) |
| 4. Transações | Uma única transação resolve o lote de pendências. A limpeza usa a lista do início do trabalho e confere a última tentativa antes de remover cada linha. | [SyncIssueTracker](../../sources/mirror-core/sync-engine/SyncIssueTracker.swift) |
| 5. Agendamento | A escolha entre varredura completa, eventos, tentativas, auditoria e espera é testável sem iniciar uma cópia. | [SyncScheduler](../../sources/mirror-core/service/SyncScheduler.swift) |
| 6. Motor | A busca de arquivos movidos, a medição e aplicação das exclusões e o acompanhamento de pendências ficam separados. O motor ainda coordena a ordem e as validações. | [MoveResolver](../../sources/mirror-core/sync-engine/MoveResolver.swift), [DeletionExecutor](../../sources/mirror-core/sync-engine/DeletionExecutor.swift) e [SyncRunner](../../sources/mirror-core/sync-engine/SyncRunner.swift) |
| 7. Falhas | Autorizações e retomadas dependem da gravação. Pausas e interrupções têm efeito imediato, com aviso e nova tentativa de gravação quando necessário. | [Configuração](../../sources/mirror-core/service/MirrorService+Configuration.swift) |
| 8. Manutenção | A montagem do estado geral, os comandos do dispositivo, a auditoria e o cadastro de pastas têm responsabilidades explícitas. Foram retiradas verificações repetidas e leituras forçadas de opcionais. | [StatusBuilder](../../sources/mirror-core/service/StatusBuilder.swift) e [organização](DEVELOPMENT.md) |
| 9. Componentes | Tipografia, tamanhos de ícones e espaçamentos recorrentes ficam em definições compartilhadas. O painel de progresso ganhou arquivo próprio. | [WorkspaceLayout](../../sources/mirror/components/WorkspaceLayout.swift) e [OverviewProgress](../../sources/mirror/features/OverviewProgress.swift) |
| 10. Medição | Novos cenários medem eventos, resolução de pendências e custo do estado com até 100 pastas. | [Benchmarks](../../tests/mirror-core-tests/Benchmarks.swift) |

O arquivo principal do serviço passou de 618 para 448 linhas, o de agendamento passou de 551
para 397 e o SyncRunner passou de 778 para 727. Parte do código foi redistribuída. Os módulos novos
também adicionam validações. O objetivo é facilitar mudanças e testes isolados.

## Mudanças perceptíveis no uso

- **Atividade.** Os intervalos móveis de 7 e 30 dias agora têm uma identidade estável durante a
  consulta. Antes, recalcular a data inicial podia fazer a tela descartar o próprio resultado.
  A busca espera 180 ms após a digitação para evitar consultas a cada tecla.
- **Exportação.** CSV, TXT e log técnico usam um leitor separado e um buffer de aproximadamente
  64 KiB. A gravação termina em um arquivo temporário na pasta escolhida e só então substitui
  o arquivo final. A ordenação e os filtros foram preservados. As APIs que retornam uma string
  inteira continuam disponíveis para compatibilidade.
- **Ajustes.** Quando uma pausa ou remoção não puder ser salva, o serviço tenta novamente a cada
  verificação de saúde. Se o app for encerrado enquanto o aviso persistir, o próximo lançamento
  poderá usar a última configuração gravada. Uma nova autorização que falhou precisa ser repetida.

## Desempenho medido

### Processamento e interface

| Cenário | Antes | Depois | Redução de tempo |
|---|---:|---:|---:|
| 1.000 escopos independentes | 112,17 ms | 3,19 ms | 97,2% |
| 5.000 escopos independentes | 2.523,08 ms | 15,07 ms | 99,4% |
| Resolução de 2.000 pendências | 72,11 ms | 9,32 ms | 87,1% |
| Montagem do estado com 1 pasta | 0,0356 ms | 0,0101 ms | 71,6% |
| Montagem do estado com 10 pastas | 0,1325 ms | 0,0261 ms | 80,3% |
| Montagem do estado com 100 pastas | 1,0684 ms | 0,1772 ms | 83,4% |

O teste dos diretórios mede a mediana de três execuções do agrupamento e da remoção de escopos
já cobertos. A medição das pendências inclui a consulta e a remoção em uma execução por versão.
O teste do estado usa cinco séries de 200 chamadas, após aquecimento, sem observadores, alterações
ou volume conectado. A tabela mostra o tempo médio por chamada da série mediana. O código desse
último ensaio foi executado separadamente contra os dois módulos release e incorporado à suíte.

### Carga com 4.000 arquivos pequenos e um arquivo de 400 MiB

| Sinal de visibilidade | Tempo antes → depois | CPU do processo antes → depois | Publicações antes → depois | RSS final antes → depois |
|---|---:|---:|---:|---:|
| Visível | 41,7 → 37,5 s | 5,88 → 2,30 s | 76 → 70 | 23 → 24 MB |
| Oculta | 59,0 → 51,4 s | 5,60 → 3,12 s | 30 → 26 | 13 → 23 MB |

Cada cenário teve uma execução por versão. O teste informa ao serviço se a interface está visível.
Ele mede o processo de testes e a publicação dos dados, sem desenhar uma janela interativa.
A memória residente final aumentou nas duas amostras. Uma leitura final isolada não mede o pico
nem demonstra vazamento. Não há evidência suficiente para afirmar economia de memória ou bateria.

### Cópia de 1.000 arquivos em imagem APFS

Valores em segundos. Cada rodada cria uma imagem descartável, realiza a primeira cópia, executa
uma varredura sem alterações, modifica 10 arquivos e sincroniza novamente. Os três números de
cada célula são as medições individuais na ordem de execução de cada versão.

| Etapa | Antes | Depois | Mediana antes → depois |
|---|---|---|---:|
| Primeira cópia | 10,21 / 10,09 / 10,07 | 9,10 / 14,51 / 9,63 | 10,09 → 9,63 |
| Sem alterações | 0,05 / 0,05 / 0,04 | 0,05 / 0,07 / 0,04 | 0,05 → 0,05 |
| 1% alterado | 0,15 / 0,14 / 0,13 | 0,21 / 0,22 / 0,14 | 0,14 → 0,21 |

A mediana para 10 alterações aumentou 70 ms. A variação entre as rodadas pede cautela,
especialmente porque cada imagem nova inclui o custo de confirmação das escritas do APFS.
O índice de caminhos atua na organização de eventos. Uma varredura completa com uma única
raiz não deve reproduzir o ganho medido com milhares de caminhos independentes.

**Conferência adicional.** Em um ensaio separado, cada versão criou uma imagem APFS, fez a
primeira cópia de 1.000 arquivos e executou 11 passagens consecutivas. Em cada passagem, alterei
os mesmos 10 arquivos de origem e confirmei 10 atualizações sem falhas. A mediana foi **135,85 ms
antes e 133,12 ms depois**. Os tempos variaram de 131,87 a 606,20 ms antes e de 120,98 a
172,76 ms depois. A diferença das três rodadas com imagens novas não se repetiu em regime contínuo.
A conclusão mais segura é que a cópia incremental ainda varia entre execuções. Os ganhos mais
claros estão no processamento de eventos, na resolução de pendências e na montagem do estado.

## Validação e limites

Usei o estado local existente no início da refatoração, já com as correções da rodada anterior,
como base de comparação. Os dois conjuntos de fontes foram compilados separadamente em release,
com os mesmos cenários. Os números comparam essas versões locais e não versões publicadas.
A revisão final da mensagem de restauração e da proteção de opcionais no monitor de saúde veio
depois das medições. O comportamento final foi validado pela suíte do projeto.

- **Resultado final de `scripts/test.sh --disk`** em 108,93 s. O Swift Testing listou 184 testes
  em 29 suítes. **177 passaram, 7 foram pulados e nenhum falhou.** Os sete opcionais incluem
  seis medições e um ensaio de uso contínuo. Cinco dos seis cenários de desempenho também
  foram exercitados separadamente. A compilação release terminou sem avisos.
- Oito novos testes em [RefactoringTests](../../tests/mirror-core-tests/RefactoringTests.swift)
  cobrem equivalência de escopos, ordem de agendamento, limite de eventos, invalidação dos dados
  da interface, proteção de registros recentes, reversão de transações, exportação e pausa.
- Na primeira passagem completa, o caso C-04 detectou que o aviso genérico havia perdido a
  explicação sobre restauração de configuração. O serviço agora distingue as pastas que entraram
  em revisão por restauração nessa sessão. O teste original foi preservado.
- Foram geradas telas de Visão geral, Pastas, Atividade e Ajustes com dados simulados, nos temas
  claro e escuro, além de exemplos de pausa e transferência em janela compacta. A inspeção visual
  incluiu a tela de Atividade, a Visão geral e a transferência em modo escuro.
- O ambiente usou pastas temporárias e imagens de disco descartáveis. Nenhum teste precisava da
  configuração real do usuário. Não houve instalação, publicação ou substituição do aplicativo.
- Permanecem fora das medições o desempenho de um SSD ou HD USB físico, energia, uso contínuo
  por horas e o pico de memória ao exportar centenas de milhares de registros. A bateria específica
  do arquivo de 3 GiB não foi executada nesta comparação.

## Reprodução

Na raiz do projeto, com as ferramentas de linha de comando do macOS instaladas, execute as
baterias uma de cada vez. A primeira inclui imagens temporárias APFS e exFAT. A segunda mede
os cenários usados no relatório.

```sh
scripts/test.sh --disk
MIRROR_BENCH=1 MIRROR_BENCH_FILES=1000 scripts/test.sh -c release \
  --filter 'eventBatch|issueBatch|interfaceCost|manySmallFiles|statusScaling'
swift build -c release
git diff --check
```

Os tempos devem ser comparados no mesmo equipamento e com carga semelhante. A compilação e
as medições locais não produzem um instalador. Os procedimentos de validação física continuam
em [Homologação](HOMOLOGACAO.md).
