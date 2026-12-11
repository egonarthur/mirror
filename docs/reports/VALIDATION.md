# Relatório de validação

## Versão 1.1.1 — origem primeiro e ícone (2026-12-10)

- Primeira abertura orienta adicionar a pasta de origem; sidebar e menu usam a mesma etapa, sem indicar desconexão antes de configurar uma associação.
- Ícone vetorial redesenhado, com representações de 16 a 1024 px; sem recursos externos.
- Suíte completa: 137 testes declarados, 133 aprovados, 4 opcionais pulados e 0 testes com falha. Quatro testes novos também passaram isoladamente.
- Uma mensagem técnica SQLite 10 ocorreu na execução completa; preservada no relatório, sem causa isolada. Não ocorreu na execução dos novos testes isolados.
- Núcleo preservado. Validação visual isolada; sem instalação ou homologação física.
- Evidências e pacote: [INTERFACE-1.1.1](INTERFACE-1.1.1.md).

## Versão 1.1.0 — interface (2026-12-10)

- Suíte completa: 133 testes declarados, 129 aprovados, 4 opcionais pulados e 0 falhas na execução final.
- Uma falha intermitente de classificação de ejeção ocorreu na primeira execução; reteste isolado e segunda suíte completa passaram. A causa não foi isolada.
- 118 capturas finais em claro/escuro, diferentes dimensões e estados, somente com dados fictícios e sem serviço real.
- Núcleo e testes anteriores inalterados. Release arm64, assinatura ad-hoc e DMG verificados; não instalado.
- Não homologado em hardware físico. Não houve automação de cliques ponta a ponta nem medição prolongada de segundo plano.
- Relatório, decisões, medições e evidências: [INTERFACE-1.1.0](INTERFACE-1.1.0.md). Auditoria: [AUDIT-6](AUDIT-6.md).

## Versão 1.0.6 — autorização por dispositivo (2026-12-10)

### Executado de fato
- **Bateria completa** `scripts/test.sh --disk`:
  - `Test run with 128 tests in 18 suites passed`;
  - **124 aprovados, 4 pulados por desenho** (resistência e benchmarks), **0 falhas**, 0 avisos.
- **Novos testes:** `perDeviceAuthorization` e `storageDuringFirstCopy`.
- **Telas:** renderizadas fora da tela pelo modo de depuração `--render-screens`, com dados fixos e
  sem serviço, e conferidas visualmente:
  - adicionar (pasta Mirror, raiz, pasta personalizada, pasta criada e vazia, pasta ocupada sem e com
    autorização, conflito, espaço insuficiente);
  - alterar destino e autorizar no dispositivo;
  - Visão geral com barra de espaço e avisos;
  - Pastas;
  - Ajustes com a pasta padrão.

  O exame corrigiu três problemas:
  - o botão de subpasta recomendada não aparecia;
  - o texto prometia confirmação "item a item";
  - uma pasta não autorizada exibia um destino.
- **Isolamento conferido ao final:**
  - nenhuma imagem montada;
  - nenhum `mirror-*` temporário;
  - nenhum arquivo novo em `~/Library/Preferences`;
  - preferências e configuração reais com as mesmas datas antes e depois da renderização.
- **Entregáveis:** `build/Mirror.app` 1.0.6 e `dist/Mirror-1.0.6.dmg`, verificados pelo `make-dmg.sh`.
  - Refeito após a auditoria (sem mapa de depuração): build 202612102031, CDHash
    `bcfc6c9b43a7109f4fbd4ecb23772a8709965984`, SHA-256
    `d7668972beda5c46aa047d71e582d8fe7da851f2c1336d425a2b66a38f6440e6`.
  - **Não** instalado.
- **Repositório:**
  - `egonarthur/mirror` é **privado** (`gh repo view`: `PRIVATE`);
  - a 1.0.6 foi consolidada em commit e enviada ao repositório privado após a auditoria abaixo;
    visibilidade não alterada, nenhuma Release publicada.

### NÃO executado
- **Interação real com as telas:** cliques, o seletor do macOS, criar pasta e abrir no Finder.
  Roteiros: HOMOLOGACAO M17 e M18.
- **Atualização ao vivo** do espaço durante a cópia de um único arquivo grande. O total por trabalho foi
  testado; a parcela do arquivo em andamento não foi observada em teste.

### Auditoria de privacidade e exposição (2026-12-10)
Feita somente com ferramentas locais (nenhum scanner de segredos instalado; varredura por expressões
regulares e revisão manual). Nada foi enviado a serviços externos.

Escopo:
- arquivos versionados, não versionados, ocultos e ignorados;
- os 110 objetos de todo o histórico do Git e os metadados dos commits;
- `build/Mirror.app` (executável, `Info.plist`, assinatura, comandos de carga);
- os DMGs 1.0.4, 1.0.5 e 1.0.6, montados somente leitura.

Resultado:
- **Nenhuma credencial:** nenhuma chave de API, token, senha, chave privada, certificado, `.env`,
  `.p12`, perfil de provisionamento, banco, log, configuração real ou *bookmark*, nem nos arquivos nem
  no histórico.
- **Commits:** autor "Arthur Egon" com e-mail *noreply* do GitHub; nenhum e-mail pessoal.
- **Executável:** o mapa de depuração continha 80 caminhos absolutos da máquina de compilação
  (`/Users/<nome>/…`). Corrigido com `strip -S` no `build-app.sh`. O DMG 1.0.6 refeito não contém
  nenhum. Os DMGs 1.0.4 e 1.0.5 (locais, fora do Git) ainda contêm e não devem ser distribuídos.
- **Documentação:** o nome e a capacidade do SSD pessoal e o hardware foram trocados por descrições
  genéricas. O `CLAUDE.md` mantém o caminho do SSD pessoal como regra operacional de isolamento; revisar
  antes de uma publicação pública.
- **Histórico do Git** (não reescrito): ainda contém o nome do SSD pessoal, sua capacidade, o hardware
  e um UUID de exemplo antigo. Nenhum item é credencial. Para publicar, a opção recomendada é um
  repositório público novo, a partir de um único commit do estado atual, sem reescrever este.
- `.gitignore` ampliado (dados reais, certificados, chaves, editores). Nenhum arquivo versionado é
  afetado.

## Versão 1.0.5 — destinos personalizados (2026-12-10)

Detalhes: [AUDIT-5.md](AUDIT-5.md).

### Executado de fato

- **Compilação:** release e testes (Swift 6 estrito), zero avisos e zero erros.
- **Bateria completa** `scripts/test.sh --disk` (última execução, sobre o código do DMG):
  - `Test run with 126 tests in 17 suites passed`;
  - **122 aprovados, 4 pulados por desenho** (resistência e 3 benchmarks, que só rodam quando
    pedidos), **0 falhas**.
- **19 testes novos**, todos aprovados:
  - 13 de regras e motor (diretórios temporários);
  - 6 de serviço com imagens `hdiutil` APFS/exFAT descartáveis montadas com `-nobrowse`.
  Eles cobrem:
  - raiz, pasta escolhida e Mirror ao mesmo tempo;
  - várias associações;
  - pasta ocupada, duplicados, sobreposições, maiúsculas e NFC/NFD;
  - mudança de destino com e sem reaproveitamento, cópia antiga idêntica byte a byte;
  - remoção que preserva os arquivos;
  - desconexão no meio de uma cópia de 300 MB e remontagem em outro caminho;
  - dispositivo errado com o mesmo nome, intocado;
  - links e escapes;
  - exclusões legítimas, falhas de leitura e exclusões em massa;
  - dispositivo cheio;
  - atualização a partir da 1.0.4 (nenhum arquivo regravado: inodes e conteúdo iguais).
- **Prova de que nada fora das pastas autorizadas muda:**
  - impressão digital (tipo, tamanho, data, flags, SHA-256) de todo o volume, exceto as pastas
    gerenciadas e `Mirror/.mirror`, antes e depois;
  - nas pastas-mães, só a data e o tamanho da entrada são ignorados.
- **Isolamento conferido ao final:**
  - nenhuma imagem de teste montada (a única montada é `dist/Mirror-1.0.4.dmg`, aberta fora dos testes);
  - nenhum `mirror-*` no diretório temporário;
  - nenhum arquivo novo em `~/Library/Preferences`;
  - nenhum uso do SSD pessoal do desenvolvedor, de arquivos pessoais ou da configuração real.
- **Entregáveis:** `build/Mirror.app` 1.0.5 e `dist/Mirror-1.0.5.dmg`, verificados pelo
  `make-dmg.sh` (assinatura, arm64, conteúdo, CDHash igual ao do app).
  - SHA-256 `20f4bc4fba3caf0d30911523ab54ed3aee3bf7a766714761a31006dce14cc358`.
  - O app **não** foi instalado.

### NÃO executado
- Roteiros físicos M15 e M16, nem os anteriores (M1–M14), em dispositivo real.
- Interface: compilada, mas as telas novas (adicionar, alterar destino, barra de espaço, pasta padrão)
  não foram abertas nem clicadas nesta validação.

## Versão 1.0.4 — consolidação e distribuição (2026-12-10)

Detalhes das verificações: [AUDIT-4.md](AUDIT-4.md).

### Executado de fato

**Compilação:** limpa em release e com testes em debug (Swift 6 estrito). Zero avisos, zero erros.

**Suíte completa** (`scripts/test.sh --disk`):
- 107 testes declarados: **103 executados, todos aprovados** (≈78 s), e 4 opcionais não executados nesta
  versão (3 benchmarks: `manySmallFiles`, `largeFile`, `interfaceCost`; e o uso contínuo `Soak`);
- contagem conferida no log: 103 linhas "✔ Test" (sem a linha-resumo), 4 "➜ … skipped", 0 falhas.

**Ejeção durante cópia** (`ejectDuringLargeReplace`, imagem APFS de 1,4 GB, serviço real,
`diskutil unmount` sem força):
- ejeção concluída em 0,3 s;
- arquivo anterior idêntico; nenhum temporário restante; histórico "ejetado";
- retomada automática após reconectar.

**Controle do mesmo teste** sem a aprovação de desmontagem:
- a desmontagem **falha** (volume ocupado). Isso confirma a lacuna.

**Outro dispositivo com o mesmo caminho e `st_dev`** (`identityCheckedBeforeDestructiveOps`):
- substituição, movimento, exclusão e o trabalho inteiro foram recusados; nada foi alterado.

**Custo da conferência de identidade** (10 mil repetições, SSD interno):
- ≈20 µs por operação. Numa primeira cópia de 100 mil arquivos, isso dá ≈2 s em ≈1.261 s.

**Isolamento:**
- lista de `~/Library/Preferences` idêntica antes e depois da suíte completa;
- nenhuma imagem montada ao final;
- removidos 27 arquivos de preferências vazios e 2,3 GB de um diretório temporário deixados por
  execuções de testes anteriores.

**Aplicativo** `build/Mirror.app` 1.0.4 (build 202612101856, recompilado após a mudança das pastas para minúsculas; código idêntico):
- assinatura válida (*ad hoc*), arm64;
- 4 arquivos; apenas bibliotecas do sistema;
- sem ferramentas de desenvolvimento;
- nenhum arquivo de código mais novo que o executável.

**Instalador** `dist/Mirror-1.0.4.dmg` (1,4 MB, UDZO, HFS+, volume "Mirror"):
- `hdiutil verify` OK; SHA-256 conferido;
- monta; conteúdo visível = `Mirror.app` + atalho `Applications → /Applications`;
- ícone do volume presente;
- app interno com o **mesmo CDHash** (`8b337dfbbc8da58fd49c20b76911f6bef89891e4`) e o mesmo executável do
  `build/Mirror.app`.

**Seus dados e o sistema:**
- o SSD pessoal do desenvolvedor, arquivos pessoais e preferências reais do app não foram usados;
- nada foi instalado;
- nenhum disco real foi ejetado ou desconectado;
- o Mac não foi colocado em repouso, reiniciado nem desligado.

### NÃO executado

- **Testes físicos M1–M14**, incluindo:
  - ejeção pelo Finder real;
  - remoção do cabo;
  - repouso, desligamento e reinício reais;
  - queda de energia;
  - SSD usado em outro computador;
  - instalação e atualização pelo DMG.
- **Assinatura com certificado próprio** e manutenção das permissões entre atualizações.
- **Abertura do DMG pelo Finder:** a janela e o arraste não foram vistos, porque o DMG só foi montado
  fora de `/Volumes`, de forma invisível ao Finder.
- **Benchmarks e uso contínuo:** não repetidos. As mudanças de código são a aprovação de desmontagem e
  uma leitura de marcador por operação destrutiva, com custo medido acima.

---

## Versão 1.0.3 — preparação para homologação física (2026-12-10)

### Executado de fato

| Item | Como | Resultado |
|---|---|---|
| Compilação | limpa (debug com testes) e release, Swift 6 estrito | zero avisos, zero erros |
| Suíte completa | `scripts/test.sh --disk` | 105 testes declarados; **102 executados, todos aprovados** (≈74 s); os opcionais rodaram à parte |
| Uso contínuo | `MIRROR_SOAK=20 … --filter Soak` | aprovado; memória sem tendência de alta, descritores constantes, conteúdo idêntico |
| Benchmarks | `MIRROR_BENCH=1 … -c release --filter Benchmarks` | 3/3 aprovados; números em PERFORMANCE.md, comparáveis aos anteriores |
| App real em segundo plano | `build/Mirror.app` com pasta pessoal isolada, imagem APFS, ~10 alterações/s | PERFORMANCE.md › "Aplicativo real em segundo plano" |
| Defeito de fila (alterações perdidas até a reconciliação horária) | encontrado no app real; teste de serviço novo | falha sem a correção, passa com ela; app real converge em ≤ 15 s (10/10) |
| Pacote | `build/Mirror.app` 1.0.3 | assinatura válida, um executável, nenhum agente/daemon/item auxiliar. **Não instalado** |
| Seus dados | configuração real, banco real, SSD pessoal | não usados; a medição alterou só a posição salva da janela nas preferências do app (1 pixel), restaurada e conferida idêntica |

### NÃO executado

Nenhum teste físico (M1–M11). Não medidos: janela aberta e visível na tela; janela minimizada; dispositivo
USB real; permissões do macOS mantidas entre atualizações com certificado próprio.

---

## Versão 1.0.2 — homologação (2026-12-10)

### Executado de fato

| Item | Como | Resultado |
|---|---|---|
| Compilação | debug e release, Swift 6 com concorrência estrita | zero avisos, zero erros |
| Suíte completa | `scripts/test.sh --disk` | 98 testes executados, todos aprovados (≈78 s); 3 opcionais (benchmarks, uso contínuo) não executados por padrão. Inclui os 82 da 1.0.1 (2 reescritos para o novo comportamento: A-07, A-10) e 18 novos |
| Disco que não responde (volume simulado preso numa chamada do sistema) | teste C-01 com imagem APFS | fila de controle continua respondendo; nenhuma nova consulta ao volume enquanto preso; estado "não está respondendo"; recuperação sozinha; encerramento em < 10 s; nenhum processo filho do serviço |
| Trabalho preso | teste C-02 | no máximo um worker abandonado; recuperação quando a chamada volta |
| Simulação adversarial longa | 40 sementes × 150 rodadas, **duas execuções** | 1ª: 39/40 — semente 121 acusou cópias novas sob pasta ilegível (diagnóstico abaixo). 2ª, após refinar o invariante: **40/40 aprovadas**: 40.483 operações, 6.000 trabalhos, 3.254 falhas injetadas, 316 interrupções, 862 áreas ilegíveis, 661 adulterações do espelho, 3.780 arquivos "sendo salvos". Origem intacta; nunca conteúdo parcial ou de outro arquivo; convergência em ≤ 2 passadas em todas as sementes |
| App | `scripts/build-app.sh` → `build/Mirror.app` 1.0.2 | assinatura ad hoc válida; um único executável; nenhum agente, daemon ou item auxiliar no pacote. **Não instalado** |
| Processos e sistema após os testes | `pgrep`, `hdiutil info`, `~/Library/LaunchAgents` | nenhum processo Mirror ou `hdiutil` remanescente, nenhuma imagem montada, nenhum agente instalado |

**Semente 121 (1ª execução):** uma pasta-mãe renomeada na origem foi renomeada no espelho (comportamento
da 1.0.1), levando junto as cópias antigas de uma subpasta que estava ilegível naquele trabalho. Nada foi
lido da área ilegível nem apagado; as cópias foram preservadas — o comportamento desejado. O invariante do
teste ("nada muda sob uma área ilegível") não previa a renomeação da pasta-mãe; passou a exigir que as cópias
já existentes fiquem idênticas e que as chegadas sejam conteúdos legítimos daquele caminho. Teste
determinístico novo: `renamedParentWithUnreadableChild`. A semente não reproduz isoladamente (depende de
tempo real: regra de 2 s de estabilidade).

### NÃO executado

Nenhum teste em hardware físico. Roteiro: [HOMOLOGACAO.md](../development/HOMOLOGACAO.md) M1–M11.
Em particular, **não verificados**: ciclo de vida real do app (fechar janela, Monitor de Atividade, forçar
encerramento, item de abertura — M11), App Nap com a janela fechada, disco físico que não responde,
desempenho de cópia (benchmarks não refeitos), uso contínuo da 1.0.2.

---

## Versão 1.0.1 — homologação (2026-12-09)

### Executado de fato

| Item | Como | Resultado |
|---|---|---|
| Compilação | debug e release, Swift 6 com concorrência estrita | zero avisos, zero erros |
| Suíte padrão | `scripts/test.sh` | 82 testes declarados em 13 suítes (os de desempenho e de uso contínuo só rodam quando pedidos), todos aprovados. Inclui os 57 anteriores, 19 regressões da auditoria e a simulação adversarial (5 sementes × 80 rodadas) |
| Com imagens de disco | `scripts/test.sh --disk` | todos aprovados (≈95 s), incluindo 4 testes novos de homologação |
| Teste de caos (2 pastas, desconexões com/sem aviso, repouso, temporários órfãos) | repetido 4 vezes | 4/4 aprovados; convergência verificada por SHA-256 |
| Simulação adversarial longa | 40 sementes × 150 rodadas | **aprovada**: 40.083 operações na origem, 6.000 trabalhos, 3.537 falhas injetadas, 335 interrupções, 862 áreas ilegíveis, 639 adulterações do espelho, 3.739 arquivos "sendo salvos". Origem intacta em todos os trabalhos; nunca conteúdo parcial ou de outro arquivo no espelho; convergência em 2 passadas em todas as sementes; 7 regravações invisíveis por metadados encontradas e corrigidas pela verificação de integridade |
| Uso contínuo | 20 min e 10 min | ver [PERFORMANCE.md](PERFORMANCE.md) — memória e threads estáveis; vazamento de descritores identificado no código auxiliar de teste e corrigido |
| Confirmação de gravação por formato | imagens APFS, HFS+, exFAT, FAT32 | `F_BARRIERFSYNC` e `F_FULLFSYNC` retornam sucesso nos quatro; exFAT/FAT32 passam a usar `F_FULLFSYNC` por não terem *journaling* |
| App | `scripts/build-app.sh` → `build/Mirror.app` 1.0.1 | assinatura ad hoc válida (`codesign --verify --deep --strict`). **Não instalado** |

Defeitos encontrados **durante** esta etapa pelos testes novos (já corrigidos): A-26 (motor não aplicava
exclusões a escopo dentro de área excluída — simulação), A-30 (renomeação de pasta deduzida sem arquivos),
duas lacunas do modelo do próprio teste (investigadas e documentadas) e o vazamento de descritores do
auxiliar de testes.

### NÃO executado

Nenhum teste em hardware físico nem de longa duração real foi executado. Roteiro para execução:
[HOMOLOGACAO.md](../development/HOMOLOGACAO.md) (M1–M10). Em particular, **não foram verificados**:
remoção física do cabo, ejeção pelo Finder, repouso real, desligamento abrupto, abertura no login
(incluindo a correção A-29), dispositivo cheio real, iCloud real, permissões TCC, 7 dias de uso,
dispositivo diferente com o mesmo nome, comportamento de `F_FULLFSYNC` em hardware USB real.

---

## Versão 1.0.0

Data: 2026-12-09 · Versão 1.0.0 · macOS 26 (Darwin 25.4), Apple Silicon, Swift 6 (Command Line Tools, sem Xcode).

## Executado de fato

| Item | Como | Resultado |
|---|---|---|
| Compilação | `swift build` debug e release, concorrência estrita | Zero avisos, zero erros |
| Testes automatizados | `scripts/test.sh` | 57 testes em 9 suítes, todos passando (~3 s) |
| Integração com imagens de disco | `scripts/test.sh --disk` (APFS e exFAT via `hdiutil`) | Todos passando (~18 s): fluxo completo do serviço, FSEvents, desconexão, reconexão, impostor com o mesmo nome, exFAT sem exclusões espúrias |
| Reprodução da falha do openrsync | subpasta `chmod 000` na origem | openrsync apagou as cópias (reprodução manual em diretório temporário, etapa 1); o Mirror não apaga (teste automatizado) |
| Desempenho | `MIRROR_BENCH=1` em imagens APFS temporárias | Ver [PERFORMANCE.md](PERFORMANCE.md) — somente números medidos |
| App em execução | `build/Mirror.app` aberto localmente | ~41 MB de memória, 0,0% de CPU ocioso, 3 threads |
| Telas | renderização offscreen (build de depuração, `--render-screens`) em claro e escuro | Defeitos visuais encontrados e corrigidos |
| Sem rede | busca no código por APIs de rede | Nenhuma |
| Assinatura | `codesign --verify --deep --strict` | Válida (ad hoc, runtime endurecido) |

Todos os testes destrutivos usaram diretórios temporários ou imagens de disco criadas e descartadas
pelos próprios testes. Nenhum arquivo pessoal e nenhum dispositivo real (em particular o SSD pessoal do desenvolvedor)
foi usado.

## NÃO executado (depende de hardware físico, do sistema ou de tempo prolongado)

Os procedimentos abaixo estão descritos em [TESTING.md](../development/TESTING.md#procedimentos-manuais-dependem-de-hardware-ou-do-sistema)
e **não foram executados** nesta entrega:

| # | Cenário | Observação |
|---|---|---|
| M1 | Remoção física do cabo durante cópia | Simulado com desmontagem de imagem de disco; remoção física não testada |
| M2 | Ejetar pelo Finder durante cópia | Não testado |
| M3 | Repouso/despertar reais | Lógica coberta por revisão; não testado com repouso real |
| M4 | Reinício/desligamento abrupto | Recuperação de temporários órfãos testada; reinício real não |
| M5 | Abertura no login | Não testado (exige encerrar a sessão) |
| M6 | Dispositivo cheio | Verificação prévia de espaço coberta por código; cenário completo não testado |
| M7 | Arquivos do iCloud não baixados | Detecção *dataless* testada com flag simulada; iCloud real não |
| M8 | Permissão de pastas protegidas (TCC) | Não testado |
| M9 | Longa duração (≥ 7 dias) | Não testado |

## Conclusão

O núcleo (varredura, planejamento, cópia segura, proteções, recuperação, armazenamento) está
validado por testes automatizados, inclusive em sistemas de arquivos reais montados a partir de
imagens. A validação em hardware físico e de longa duração deve ser feita pelos procedimentos M1–M9
com um dispositivo de teste antes de confiar o único backup dos dados ao aplicativo.
