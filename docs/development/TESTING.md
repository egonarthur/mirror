# Testes

Testes automáticos com **Swift Testing**: sem Xcode o XCTest não existe, e o Swift Testing está nas
Command Line Tools fora do caminho padrão (`scripts/test.sh` passa os caminhos). Com Xcode instalado o
script também funciona. Testes que dependem de hardware real estão em [HOMOLOGACAO.md](HOMOLOGACAO.md).

## Como executar

```sh
scripts/test.sh                                   # unidade, motor, segurança, regressões, simulação adversarial (≈30 s)
scripts/test.sh --disk                            # + imagens APFS/exFAT, serviço completo, ejeção, caos (≈100 s)
scripts/test.sh --filter RootMirror               # só uma suíte (qualquer argumento do swift test)
MIRROR_SIM_SEEDS=40 MIRROR_SIM_ROUNDS=150 scripts/test.sh --filter Adversarial   # bateria longa (≈7 min)
MIRROR_SIM_SEED=103 scripts/test.sh --filter Adversarial        # repetir uma semente
MIRROR_SOAK=20 scripts/test.sh --disk --filter Soak             # uso contínuo por 20 min
MIRROR_BENCH=1 scripts/test.sh -c release --filter Benchmarks   # desempenho (PERFORMANCE.md)
MIRROR_BENCH=1 MIRROR_BENCH_FILES=10000 scripts/test.sh -c release --filter manySmallFiles   # só um tamanho
MIRROR_BENCH=1 scripts/test.sh --disk --filter interfaceCost     # estados publicados com/sem janela
```

`scripts/make-dmg.sh` não é um teste, mas recusa o pacote se o app, a assinatura ou o DMG divergirem
([BUILD.md](BUILD.md)).

**Relatar contagens:** use a linha `Test run with N tests` e conte à parte aprovados (`✔ Test`, sem a
linha-resumo), pulados (`➜`) e falhas (`✘`). Sem `--disk`, os testes com imagens de disco aparecem como
pulados.

## Isolamento

Regra permanente: nenhum teste, medição ou script de desenvolvimento cria, altera, apaga ou lê como
entrada dados reais do usuário.

- `Sandbox` (motor): origem e "dispositivo" em diretórios temporários próprios, removidos ao final.
- `DiskImage` (integração e benchmarks): imagens `hdiutil` temporárias montadas com `-nobrowse`.
  Desmontagens só dessas imagens.
- `ServiceHarness` (serviço completo): suporte, banco, configuração e **preferências** dentro de um
  diretório temporário. Preferências usam `UserDefaults(suiteName:)` com caminho absoluto, então nada vai
  para `~/Library/Preferences`. Lista de volumes simulada: o serviço só enxerga as imagens do teste.
- A aprovação de ejeção (`approveUnmounts`) só é ligada no teste de ejeção e só age sobre o volume dele.
- Proibido: dados pessoais, `~/Library/Application Support/Mirror`, preferências reais, `/Volumes/NVMe`
  ou qualquer disco real; ejetar discos reais, repouso, reinício, desligamento, instalar o app.

Ao terminar uma bateria, confira que não sobrou nada:

```sh
hdiutil info | grep -i mirror                          # nenhuma imagem montada
ls -d "${TMPDIR}"mirror-* 2>/dev/null                  # nenhum diretório temporário
ls -t ~/Library/Preferences | head                     # nenhum arquivo novo
```

## Cobertura

| Área | O que é verificado | Onde |
|---|---|---|
| Funcional | primeira cópia (vazios, ocultos, espaços, Unicode/CJK, 10 níveis, links, permissões), incremental sem recópia, modificação, exclusão, renomeação de pasta = `rename`, arquivo grande movido = `rename`, só maiúsculas, mudança de tipo, destino adulterado, pastas homônimas, exclusões configuradas, arquivos grandes | `SyncEngineTests` |
| Planejamento (puro) | listagem incompleta nunca gera exclusão, nome ilegível protege o correspondente, tolerância de data por formato, colisão de maiúsculas, NFC/NFD, limite FAT32, AppleDouble, *dataless*, itens especiais | `UnitTests` |
| Origem | idêntica byte a byte e em metadados após todos os cenários; subpasta ilegível não apaga cópias (falha reproduzida no openrsync); raiz ausente ou substituída; arquivo ilegível isolado | `SyncEngineTests`, `ReliabilityTests` |
| Destino confinado | guarda recusa caminhos fora da área e outro dispositivo; escape por link bloqueado; pasta-mãe ausente (nada criado); destinos recusados (raiz, `Mirror`, `.mirror`, ocultos, sistema, nomes, sobreposição, maiúsculas, NFC/NFD); pasta ocupada nunca adotada; pasta substituída | `CustomDestinationTests`, `CustomDestinationDiskTests` |
| Modo raiz direta | só itens criados pelo Mirror; conflitos e itens alheios preservados; substituição e corrida; registro corrompido nunca amplia autorização; barreira de exclusões; renomeações; durabilidade | `RootMirrorTests` |
| Identidade | impostor com o mesmo nome intocado; outro marcador no mesmo caminho e `st_dev` (início, antes de cada substituição, movimento e exclusão) | `DiskImageIntegrationTests`, `HomologationTests` |
| Autorização | escolher dispositivo não copia nada; autorização por pasta; voltar ao dispositivo anterior restaura destinos; outros dispositivos intocados; origem escolhida antes do destino | `CustomDestinationTests`, `CustomDestinationDiskTests`, `SourceFirstSetupTests` |
| Exclusões em massa | retém, libera com confirmação, não atrapalha exclusões normais, histórico vazio, pasta em revisão | `SyncEngineTests`, `ReliabilityTests` |
| Falhas | arquivo sendo salvo, cancelamento no meio de cópia grande, temporários órfãos, arquivo bloqueado (`uchg`), confirmação de gravação falhando, dispositivo cheio, eventos perdidos/duplicados/fora de ordem | `SyncEngineTests`, `ReliabilityTests`, `HomologationTests` |
| Dispositivo | desconexão sem aviso, montagem sem notificação, marcador ilegível, disco que não responde (fila de controle livre, sem threads acumuladas, recuperação sozinha), **ejeção durante substituição de 1 GB** | `DiskImageIntegrationTests`, `DiskChaosTests`, `HomologationTests` |
| Integridade | detecção por `ctime` (APFS), verificação honesta, retomável por caminho, cede vez a eventos, sem laço com dispositivo falhando | `HomologationTests` |
| Alteração contínua | pico curto, salvamentos ocasionais, fluxo contínuo, conferência periódica, relógio voltando; integração: fluxo reconhecido e, ao parar, tudo chega ao dispositivo | `ChurnMonitorTests` (`UnitTests`), `DiskImageIntegrationTests` |
| Armazenamento | pendências, filtros, escape de `LIKE`, CSV, retenção, configuração corrompida → backup, banco danificado | `UnitTests`, `ReliabilityTests` |
| Atualização | configuração e marcador da 1.0.4 aceitos sem regravar nenhum arquivo | `CustomDestinationTests`, `CustomDestinationDiskTests` |
| Simulação adversarial | ver abaixo | `AdversarialSimulationTests` |
| Uso contínuo | memória, threads, descritores e banco estáveis; conteúdo final idêntico | `SoakTests` |
| Interface (regras) | comandos por conexão/pausa/autorização, rótulos, caminhos curtos, proporções de armazenamento, títulos de estados incompletos, tradução de cada opção de local (`DestinationOption`), visão geral | `tests/mirror-presentation-tests` |

### Simulação adversarial

`AdversarialSimulationTests` gera sequências aleatórias reprodutíveis (semente) de criação, modificação,
exclusão, renomeação e movimentação, mudanças de tipo, links, renomeação só de maiúsculas, nomes NFD,
arquivos grandes com o mesmo tamanho e data, arquivos "sendo salvos", conteúdo excluído por padrão e
adulteração manual do espelho. Cada trabalho recebe aleatoriamente: escopo completo ou os escopos que os
eventos indicariam (com perdas, duplicatas, ordem trocada e escopos inexistentes), uma subpasta ilegível,
falhas injetadas (`FaultInjection`) e interrupção num ponto arbitrário.

Invariantes **após cada trabalho**: a origem não muda; todo arquivo do espelho tem um conteúdo completo
que existiu naquele caminho; a cópia de uma área ilegível permanece idêntica; nenhum temporário fora da
área interna. Ao final, com as condições restabelecidas: no máximo 3 passadas até estabilizar, verificação
de integridade, e espelho == origem por SHA-256, sem pendências nem temporários.

## Telas

`swift build` e `.build/debug/Mirror --render-screens <diretório>` (acrescente `dark` para o tema escuro)
renderizam cada tela com snapshots fixos, preferências temporárias e nenhuma instância do serviço.
`--render-benchmark` limita a quatro telas. Só existe em DEBUG. As capturas ficam fora do repositório e
não substituem testes de interação, permissões TCC ou hardware.

Revisão manual da seleção de dispositivo (cenário `setup-connected`, dois volumes):

1. Os dois volumes começam desmarcados e **Continuar** desabilitado.
2. Clicar num volume habilita **Continuar**; clicar de novo desmarca e desabilita.
3. Selecionar o primeiro e depois o segundo deixa só o segundo marcado.
4. Retirar o volume selecionado da lista e restabelecê-la deixa a seleção vazia.
5. Abrir a confirmação e cancelar não autoriza nenhum dispositivo.

## Regressões da refatoração de dezembro de 2026

`scripts/test.sh --filter RefactoringTests` cobre a comparação do índice com as regras diretas,
limite de eventos, prioridade do agendador, atualização de estatísticas e pendências, reversão
de transação interrompida, proteção de arquivos de exportação e persistência de pausa.

Para medir o agrupamento, a limpeza e o custo da interface em release, use
`MIRROR_BENCH=1 scripts/test.sh -c release --filter 'eventBatch|issueBatch|statusScaling'`.
A [comparação completa](REFATORACAO-2026-12-21.md) inclui as medições em imagens APFS.
