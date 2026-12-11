# Testes

## Como executar

```sh
scripts/test.sh                                   # unidade, motor, segurança, regressões, simulação adversarial (≈30 s)
scripts/test.sh --disk                            # + imagens APFS/exFAT, notificações perdidas, caos (≈100 s)
MIRROR_SIM_SEEDS=40 MIRROR_SIM_ROUNDS=150 scripts/test.sh --filter Adversarial   # bateria longa (≈7 min)
MIRROR_SIM_SEED=103 scripts/test.sh --filter Adversarial        # repetir uma semente
MIRROR_SOAK=20 scripts/test.sh --disk --filter Soak             # uso contínuo por 20 min
MIRROR_BENCH=1 scripts/test.sh -c release --filter Benchmarks   # medições de desempenho
MIRROR_BENCH=1 scripts/test.sh --disk --filter interfaceCost     # custo da interface com/sem janela (O-1)
scripts/make-dmg.sh                                             # empacota e verifica o DMG (não é um teste, mas falha se algo divergir)
```

## Simulação adversarial (1.0.1)

`AdversarialSimulationTests` gera sequências aleatórias reprodutíveis (semente) de criação, modificação,
exclusão, renomeação e movimentação de arquivos e pastas, mudanças de tipo, links, renomeação só de
maiúsculas, nomes Unicode NFD, arquivos grandes **com o mesmo tamanho e a mesma data** (pior caso da
detecção de movimentação), arquivos "sendo salvos", conteúdo excluído por padrão e adulteração manual do
espelho. Cada trabalho recebe aleatoriamente: escopo completo ou os escopos que os eventos indicariam —
com perdas, duplicatas, ordem trocada e escopos inexistentes —, uma subpasta da origem ilegível, falhas
injetadas (`FaultInjection`: E/S na cópia, falha da confirmação de gravação, `rename`/remoção/`mkdir`
recusados) e interrupção num ponto arbitrário.

Invariantes verificados **após cada trabalho**:
1. a origem não muda (tipo, tamanho, data, modo, flags e SHA-256 de cada item);
2. todo arquivo do espelho tem um conteúdo completo que existiu naquele caminho (nunca parcial, nunca de outro arquivo);
3. a cópia de uma área ilegível permanece idêntica;
4. nenhum `.partial` fora da pasta interna.

Ao final, com as condições restabelecidas: passadas completas até estabilizar (≤ 3), verificação de
integridade (deve encontrar e corrigir regravações que mantiveram tamanho e data — invisíveis por
metadados), e então espelho == origem por SHA-256, sem pendências e sem temporários.

Sem Xcode, o XCTest não existe; os testes usam **Swift Testing**, que está nas Command Line Tools
fora do caminho padrão — o script passa os caminhos. Com Xcode instalado, o script também funciona.

## Isolamento
- `Sandbox` (testes do motor): origem e "dispositivo" em diretórios temporários próprios, removidos ao final.
- `DiskImage` (integração e benchmarks): imagens `hdiutil` temporárias montadas com `-nobrowse`.
- `ServiceHarness` (serviço completo): diretório de suporte, banco, configuração e **preferências**
  próprios dentro de um diretório temporário. As preferências usam um caminho absoluto como nome de
  domínio, então nada é gravado em `~/Library/Preferences` (1.0.4). Lista de volumes simulada: o serviço
  só enxerga as imagens do teste.
- **Nenhum teste usa arquivos pessoais, as preferências ou o banco reais do app, nem dispositivos
  reais.** O SSD pessoal do desenvolvedor nunca é tocado.
- Desmontagens nos testes só ocorrem nas próprias imagens. A aprovação de desmontagem
  (`approveUnmounts`) só é ligada no teste de ejeção, e ela só age sobre o volume daquele teste.
- Proibido em testes automáticos: ejetar ou desconectar discos reais, repouso, reinício ou desligamento
  do Mac.

## Cobertura (o que é verificado automaticamente)

| Área | Testes |
|---|---|
| Funcional | primeira cópia (vazios, ocultos, espaços, acentos/Unicode/CJK, 10 níveis, pasta vazia, links relativos/absolutos, permissões), incremental sem recópia, modificação, exclusão de arquivos e pastas, renomeação de pasta = rename, arquivo grande movido = rename, renomeação só de maiúsculas, mudança de tipo, destino adulterado manualmente, pastas homônimas, exclusões configuradas, arquivos grandes (70 MB) e 300 arquivos |
| Segurança | **subpasta ilegível não apaga cópias** (falha reproduzida no openrsync), arquivo ilegível isolado, raiz da origem ausente/substituída, barreira de exclusão em massa (retém, libera com confirmação, não atrapalha exclusões normais), link no destino apontando para fora (escape bloqueado), guarda rejeita caminhos fora da raiz e outro dispositivo, origem idêntica byte a byte após clonagem (hash+metadados+flags), item estranho com o nome da pasta |
| Falhas | arquivo ainda sendo salvo (aguarda e conclui), **cancelamento no meio de cópia de 80 MB** (cópia anterior intacta, sem temporário, repetição conclui — idempotência), temporários órfãos, arquivo bloqueado (`uchg`) no destino, eventos duplicados/fora de ordem, escopo de diretório já inexistente |
| Planner (puro) | listagem incompleta nunca gera exclusão, nome ilegível protege correspondente, tolerância de mtime por formato, colisão maiúsc./minúsc., normalização Unicode, limite FAT32, AppleDouble em exFAT, arquivos *dataless* (iCloud), mudança de tipo, só permissões, itens especiais |
| Regras | padrões de exclusão, coalescência de escopos, política de exclusão em massa, retry limitado, classificação de errno, watchdog (cópia longa com progresso não é travamento), validação de origem |
| Armazenamento | ciclo de vida de pendências, filtros, escape de `LIKE`, CSV, retenção, configuração corrompida → backup |
| Regressões da auditoria 1.0.1 | confirmação de gravação falhando (cópia não instalada, nada registrado como concluído), outro marcador no mesmo caminho (no início e antes das exclusões), pendências sob área ilegível, arquivo sempre em uso, arquivos grandes de mesmo tamanho e data, pastas só com subpasta homônima, exclusão cancelável, descarga completa em exFAT/FAT32, ponto de montagem na origem, horário de verão em FAT32, data de pasta não atravessa link, item já ausente, escopo dentro de área excluída, verificação de integridade honesta/retomável/sem laço, banco danificado |
| Homologação com imagens (`--disk`) | montagem sem notificação, marcador ilegível e recuperado sem evento, verificação sem laço com dispositivo falhando, volume montado dentro da origem, **caos**: duas pastas alteradas em paralelo, desconexões com e sem aviso, repouso, temporários órfãos → convergência por SHA-256 |
| 1.0.6 | **autorização por dispositivo** (outros dispositivos intocados, inclusive com pasta "Mirror"; trocar de dispositivo não copia nada; autorização por pasta; volta ao anterior restaura destinos); **espaço na primeira cópia** interrompida e retomada; renderização das telas novas (depuração, dados fixos) |
| 1.0.5 (destinos personalizados) | Regras: raiz, pasta Mirror, `.mirror`, ocultas e de sistema recusadas; nomes incompatíveis (exFAT/FAT); conflitos (mesmo destino, sobreposição, maiúsculas, NFC/NFD); guarda restrita à pasta da associação; configuração e marcador da 1.0.4. Motor: destino na raiz **sem alterar nada fora dela** (impressão digital do dispositivo inteiro), pasta-mãe ausente (nada criado), links no destino e no caminho, pasta substituída, pasta ocupada nunca adotada, exclusões em massa e falha de leitura, clone APFS preserva a cópia antiga, limpeza de clone interrompido. Imagens (`--disk`): raiz + pasta escolhida + Mirror simultâneas, nada fora muda, persistência após reinício, pasta padrão; ocupada/duplicados/sobreposições/maiúsculas/nomes (exFAT) com consentimento retendo exclusões; mudança de destino com e sem reaproveitamento (cópias antigas idênticas), remoção preserva arquivos; **desconexão no meio de uma cópia de 300 MB**, outro ponto de montagem e dispositivo errado intocado; destino substituído e uso consentido; dispositivo cheio; **atualização a partir da 1.0.4** sem regravar nenhum arquivo |
| 1.0.4 | **ejeção durante a substituição de um arquivo de 1 GB** (serviço real, imagem de disco, `diskutil unmount` sem força): liberada em < 8 s, estado "Dispositivo ejetado", histórico "ejetado", arquivo anterior idêntico, nenhum temporário, retomada e versão nova após reconectar; **outro dispositivo no mesmo caminho e `st_dev`**: substituição, movimento, exclusão e trabalho inteiro recusados |
| 1.0.3 | **trabalho de nova tentativa não descarta alterações pendentes** (serviço real em imagem), regra de escopos cobertos, atividade declarada enquanto há trabalho pendente, arquivo salvo repetidamente é tentado de novo assim que estabiliza (intervalo não cresce); A-07 ajustado |
| Homologação 1.0.2 | pasta renomeada com subpasta ilegível (cópias levadas junto, nunca apagadas), portão de dispositivo (espera limitada, sem acúmulo, recuperação), reescrita com data restaurada durante a cópia (cópia anterior preservada), mudança na origem no meio da transferência, arquivo grande ocupado não bloqueia os demais, pendência "em uso" só pede atenção após 6 h, barreira com histórico vazio, ordem de percurso, verificação retomada por caminho, verificação cede vez a eventos, progresso gravado, reparo falho refeito honestamente, **reescrita com mesmo tamanho e data detectada** (APFS), detecção desligada sem `ctime` confiável |
| Homologação 1.0.2 com imagens (`--disk`) | **disco que não responde** (fila de controle livre, sem threads acumuladas, recuperação sozinha, encerramento em < 10 s, nenhum processo filho), worker preso limitado a um, configuração restaurada retém exclusões até a revisão terminar |
| Integração (`--disk`) | **serviço completo** em imagem APFS: escolha do destino, primeira cópia, criação/exclusão em tempo real via FSEvents, desconexão (estado "Aguardando", ponto de montagem não recriado), alterações durante a ausência, **impostor com o mesmo nome ignorado e intocado**, reconexão e reconciliação; exFAT: xattrs, AppleDouble sem exclusões espúrias, segunda passada sem nenhuma recópia |

## Procedimentos manuais (dependem de hardware ou do sistema)

Roteiro passo a passo para execução pelo usuário: [HOMOLOGACAO.md](HOMOLOGACAO.md) (M1–M16).

Execute com um dispositivo de teste — **não** com o dispositivo que guarda seus dados — ou com uma
imagem criada por `hdiutil create -size 2g -fs APFS -volname Teste teste.dmg`.

| # | Cenário | Passos | Esperado |
|---|---|---|---|
| M1 | Remoção física durante cópia | Copie um arquivo de vários GB para uma pasta monitorada; arranque o cabo no meio | "Aguardando dispositivo", sem alerta de erro; ao reconectar, a cópia recomeça; nenhum `.partial` fora de `Mirror/.mirror/tmp` |
| M2 | Ejetar pelo Finder durante cópia | Ejete o volume enquanto copia | O Finder consegue ejetar (o Mirror libera o volume em `willUnmount`) |
| M3 | Repouso | Durante uma cópia, `pmset sleepnow`; acorde | Cópia cancelada antes de dormir; reconciliação completa ~5 s após acordar |
| M4 | Reinicialização / desligamento abrupto | Com o app em uso, reinicie (ou desligue pelo botão) | Ao abrir, reconciliação completa; temporários órfãos removidos; nada perdido |
| M5 | Abertura no login | Ajustes › ativar; encerre a sessão e entre | App inicia só na barra de menus |
| M6 | Dispositivo cheio | Use imagem pequena (200 MB) e copie 300 MB | "O dispositivo está sem espaço disponível"; libere espaço → retoma em até 5 min |
| M7 | Arquivos da nuvem | Pasta com arquivos do iCloud "Otimizar armazenamento" | Arquivos não baixados ficam como pendência informativa; nada é baixado nem apagado |
| M8 | Pastas protegidas (TCC) | Adicione Documentos/Mesa | macOS pede permissão uma vez; depois funciona |
| M9 | Longa duração | Deixe rodando ≥ 7 dias com uso normal | RSS estável (ver PERFORMANCE.md), banco dentro da retenção, sem travamentos |

Esses procedimentos exigem hardware real e não são executados pelos testes automáticos. O roteiro completo está em [HOMOLOGACAO.md](HOMOLOGACAO.md).


## Interface

`tests/mirror-presentation-tests` verifica comandos condicionados à conexão/pausa/autorização, rótulos de conexão, caminhos curtos com limite de componente, proporções de armazenamento, títulos reais de estados incompletos e a tradução de cada opção de local da cópia para o destino que o serviço planeja (`DestinationOption`).

Para renderizar com isolamento: `swift build`, seguido de `.build/debug/Mirror --render-screens <diretorio>`, e novamente com `dark`. O renderizador sai antes da criação do modelo de produção; usa snapshots fixos, preferências temporárias e nenhuma instância do serviço. Só captura suas próprias janelas, posicionadas fora da tela, sem ativar o aplicativo. `--render-benchmark` limita a quatro telas. As capturas não substituem testes de interação, permissões TCC ou hardware.

As capturas geradas ficam fora do repositório.

## Seleção de dispositivo na interface

Use o cenário isolado `setup-connected` para revisar a seleção provisória. Com dois volumes elegíveis, o fluxo esperado é:

1. A tela começa com os dois volumes desmarcados e **Continuar** desabilitado.
2. Clique no primeiro volume e confirme que **Continuar** foi habilitado. Clique novamente e confirme que o botão voltou a ficar desabilitado.
3. Selecione o primeiro volume e depois o segundo. O segundo deve ser o único marcado.
4. Remova o segundo volume da lista simulada e restabeleça a lista. A seleção deve continuar vazia.
5. Selecione um volume, abra a confirmação e cancele. A escolha volta a ficar disponível para revisão e nenhum dispositivo é autorizado.
