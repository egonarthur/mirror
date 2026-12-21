# Changelog

Os relatórios citados nas versões antigas (`docs/reports/`) foram removidos na 1.3.5 e continuam disponíveis no histórico do Git.

## 1.6.9 — 2026-12-21 (logotipo)

- O Dock, a tela inicial, o menu, os Ajustes e o instalador usam o novo logotipo metálico sobre fundo escuro.

## 1.6.8 — 2026-12-21 (ícones de origem e destino)

- A Visão geral mostra o Mac com as diagonais da marca na tela e o dispositivo externo como
  um SSD horizontal. A barra lateral e as listas usam uma versão simplificada do mesmo SSD.

## 1.6.7 — 2026-12-21 (identidade visual)

- O ícone do Dock e a marca no app usam faixas sólidas e um losango central, sem efeito de vidro.
- O instalador exibe a marca e a instrução no cabeçalho, com uma seta entre o Mirror e a pasta Aplicativos.

## 1.6.6 — 2026-12-21 (transição entre abas)

- O destaque da barra lateral desliza por trás dos ícones e dos títulos. O realce ao passar
  o ponteiro acompanha a navegação sem mudar a seleção.
- A página anterior desaparece antes de a próxima ficar legível. Clicar de novo na aba ativa
  mantém o conteúdo no lugar. Com Reduzir Movimento, a troca é imediata.

## 1.6.5 — 2026-12-21 (interações e navegação)

- A Visão geral ajusta o ritmo do contador, reduz a cintilação dos nomes e troca a seta por um
  sinal de conclusão quando todas as pastas estão sincronizadas.
- A barra lateral mostra o espaço usado com uma linha fina. Conexão, pausa, retomada e mudanças
  nas listas têm transições mais suaves. A posição de leitura é mantida em memória entre abas.
- O botão de sincronização responde ao pedido imediatamente. Os ajustes confirmados e a ação
  Copiar caminho dão retorno temporário no próprio controle.
- Os indicadores contínuos da janela principal param quando ela está oculta ou quando a
  preferência Reduzir Movimento está ativa.

## 1.6.4 — 2026-12-21 (movimento na Visão geral)

- O contador de arquivos e o percentual voltaram a mudar suavemente. A velocidade e os demais
  indicadores acompanham a transição. O Mirror respeita a preferência Reduzir Movimento do Mac.
- O nome do arquivo muda com uma transição breve, sem deslocar os ícones ou as margens.
  A animação da barra de progresso pode chegar a 60 quadros por segundo enquanto há atividade.
- A barra lateral começa diretamente pelo grupo Monitoramento, sem o símbolo acima das abas.

## 1.6.3 — 2026-12-21 (desempenho e visão geral)

[Relatório de refatoração, medições e testes](docs/development/REFATORACAO-2026-12-21.md)

- O Mirror agrupa eventos consultando os diretórios ancestrais. O agendador passou a decidir a
  prioridade dos trabalhos separadamente da execução.
- O painel reutiliza estatísticas e pendências entre atualizações. A barra de progresso limita
  a frequência das animações contínuas a 30 quadros por segundo.
- Os filtros de 7 e 30 dias da Atividade mantêm a consulta estável. A exportação de histórico e
  log técnico grava em blocos e preserva o arquivo escolhido em caso de falha.
- A limpeza em lote de pendências usa uma transação. O serviço tenta persistir novamente pausas
  e interrupções de monitoramento quando a gravação falha.

- A Visão geral reserva os 100% para quando todas as pastas estão sincronizadas. Mostra a direção
  Mac → dispositivo, reduz informações repetidas e deixa mais espaço para o nome do dispositivo.
- Uma varredura incompleta preserva a última contagem confiável de arquivos e a estimativa de espaço.
  O histórico registra a duração da sincronização usando um relógio monotônico.
- O agendador filtra pastas disponíveis antes de limitar as novas tentativas. A busca de arquivos
  grandes movidos compara apenas os de mesmo tamanho e mantém a conferência do conteúdo.
- Se o Mirror não conseguir salvar os ajustes no Mac, um aviso fica visível na Visão geral até a
  próxima gravação bem-sucedida.

## 1.6.2 — 2026-12-19 (pasta em alteração contínua)

- Pasta em alteração contínua (D28 revista): enquanto ela muda, o Mirror não a sincroniza. A cada 30
  minutos ele confere a pasta: se ela estiver parada há pelo menos 5 minutos, sincroniza; se ainda estiver
  mudando, não faz nada e confere de novo 30 minutos depois. Antes, a 1.5.0 forçava uma sincronização a
  cada hora e saía do estado após 2 minutos de calma. Numa pasta com builds (`node_modules`, `.next`,
  `.git`), isso deu 269 sincronizações num dia e conferências de 30–40 minutos (35–38 mil itens) emendadas,
  que nunca terminavam de alcançar a pasta. Consequência: uma pasta que nunca para só é sincronizada quando
  parar ou quando você pedir (**Sincronizar**).
- Aviso: a Visão geral mostra **<pasta> está em alteração contínua**, com o motivo e o horário da próxima
  verificação, também quando outra pasta está sincronizando. A mensagem principal cita o nome da pasta.
- Log técnico: cada verificação que encontra a pasta ainda mudando é registrada (`churn`).
- Testes: regras novas no `ChurnMonitor` (nada roda enquanto muda; liberação só numa verificação). O teste
  de integração confirma que nenhuma sincronização acontece em mais de duas verificações com a pasta
  mudando. O teste de uso contínuo (`MIRROR_SOAK`) desliga a retenção para medir sincronizações sob carga.

## 1.6.1 — 2026-12-19 (aviso de formato)

Sem mudança no comportamento do espelho.

- Espaço: em exFAT e FAT com blocos grandes, cada arquivo ocupa um bloco inteiro, por menor que seja. Num
  SSD de 512 GB em exFAT (blocos de 128 KB), 1,19 milhão de arquivos que somam 77 GB ocupavam cerca de
  231 GB. Isso não é falha do Mirror: os arquivos apagados liberam o espaço normalmente. Agora a tela
  **Dispositivo** mostra **O formato do dispositivo desperdiça espaço** quando o desperdício é grande, com
  o tamanho dos arquivos, o espaço ocupado e uma estimativa em APFS. **Como resolver…** mostra o passo a
  passo e abre o Utilitário de Disco. A confirmação ao escolher um dispositivo com blocos grandes também
  avisa, antes da primeira cópia.
- O Mirror não formata dispositivos (ARCHITECTURE D29): reformatar apaga o volume inteiro, inclusive o que
  não é do Mirror, e fica com o Utilitário de Disco.
- Log técnico: cada passada completa registra arquivos, bytes, espaço estimado no dispositivo e o tamanho
  do bloco (`storage`).

## 1.6.0 — 2026-12-17 (mais leve)

Sem mudança no comportamento do espelho.

- Permissões: `build-app.sh` assina com o certificado local "Mirror - assinatura local" quando ele está no
  chaveiro de login, e *ad hoc* quando não está. Com o mesmo certificado em todas as versões, o macOS
  reconhece a atualização como o mesmo app e mantém o acesso a Documentos, Mesa e volumes removíveis. A
  primeira versão assinada com ele ainda pede as permissões uma vez. Como criar o certificado:
  `docs/development/BUILD.md`.
- Tamanho: o executável também perde os símbolos locais (`strip -S -x`), que só davam nomes a funções
  internas em relatórios de falha. Passou de 6,2 MB para 3,1 MB; código e comportamento não mudam.
- Código: `MirrorService.swift` (cerca de 2.200 linhas) foi dividido por assunto em cinco arquivos
  (`MirrorService`, `+Folders`, `+Scheduling`, `+Status`, `+Destinations`). É só reorganização: nenhuma
  regra mudou.

## 1.5.2 — 2026-12-17 (testes)

Sem mudança de comportamento do app: correções nos testes e medições de desempenho atualizadas.

- Testes: a integração da pasta em alteração contínua falhava sempre na bateria completa com `--disk`
  (já na 1.5.0) e passava quando rodada sozinha. O serviço reconhecia o fluxo em ~3 s mesmo com a máquina
  carregada; o problema era o teste. Com a conferência periódica reduzida a 8 s e as sincronizações mais
  lentas sob carga, uma sincronização emendava na outra e a pasta aparecia como **Sincronizando** o tempo
  todo, nunca como **Em alteração contínua**. Além disso, o teste lia só os 500 registros mais recentes do
  histórico, e a entrada ficava atrás das cópias. Agora o teste tem duas fases: fluxo pesado até o
  reconhecimento, depois fluxo leve que mantém a pasta segurada até o estado aparecer. O histórico é lido
  por tipo. O comportamento do app não muda.
- Testes: o teste de uso contínuo (`MIRROR_SOAK`) é anterior à 1.5.0 e falhava no fim. Sua carga constante é
  justamente o que a 1.5.0 reconhece como alteração contínua: com os limites reais, a pasta ficava segurada
  pelo resto da execução e o teste media uma pasta parada; no fim, a calma de 2 min passava do prazo de
  120 s. Agora ele usa limites dez vezes menores (conferência a cada 2 min), verifica que a carga é
  reconhecida e que a pasta continua sincronizando enquanto segurada, e espera a calma antes da conferência
  final.
- Benchmarks: `MIRROR_BENCH_FILES` escolhe os tamanhos do teste de muitos arquivos pequenos (por exemplo
  `10000` ou `1000,10000`), para repetir um caso sem rodar os 25 minutos da bateria. Medições completas da
  1.5.1 em `PERFORMANCE.md`: iguais ou melhores que as da 1.0.3; uma primeira cópia de 10 mil arquivos
  mais lenta (171 s) não se reproduziu em 4 repetições (99–122 s).

## 1.5.1 — 2026-12-17 (documentação e organização)

Sem mudança de comportamento.

- Documentação revista de ponta a ponta contra o código da 1.5.0:
  - `SECURITY.md` reescrito: modelo de ameaças, onde o Mirror escreve, modo raiz direta (registro de
    propriedade), aprovação de ejeção, regras de origem atualizadas (`/opt`, `/cores`, `/dev`), privacidade
    e distribuição (hardened runtime, `strip`, SHA-256 do DMG).
  - Corrigido o local padrão da cópia: desde a 1.2.0 a opção recomendada cria uma pasta nova no primeiro
    nível do dispositivo, e `Mirror/<nome>` fica em **Outros locais** (README, GUIA, CLAUDE.md, arquitetura,
    roteiro de homologação).
  - README com a ordem real da configuração (dispositivo, origem, destino).
  - `PRODUCT.md` incorporado à arquitetura; diagrama com os tipos que existem; decisões em ordem.
  - `DATA_MODEL.md`: preferências `weeklyIntegrityAudit` e `lastIntegrityAudit`, `mirrorsVolumeRoot`,
    `minimumMirrorSize`, registro `root-<id>.json` e todas as chaves da tabela `meta`.
  - `RELIABILITY.md`: seção sobre pasta em alteração contínua.
  - `TESTING.md` organizado por área (antes, por versão), com a conferência de resíduos.
  - GUIA: apêndice "Interface da versão 1.4.0" virou a seção "Conhecer a janela"; menus atuais
    (**Dispositivo › Trocar dispositivo**, **Conferir agora**).
  - `HOMOLOGACAO.md`: M15–M18 com os botões atuais, M19 no registro, caminhos do padrão atual.
- `CHANGELOG.md` na raiz do repositório (antes `docs/changes/`).
- Código: pastas com um arquivo só foram reunidas: `sync-engine/` sem subpastas, `SyncFailure` em
  `models/`, `HealthMonitor` em `service/`, telas do app em `features/`.

## 1.5.0 — 2026-12-16

- Pastas em alteração contínua: quando uma pasta recebe muitas alterações seguidas por vários minutos
  (um build, uma exportação, uma instalação, um app regravando muitos arquivos), o Mirror deixa de copiar
  a cada poucos segundos. Ele espera as alterações pararem (2 minutos de calma) e, enquanto isso, sincroniza
  a pasta no máximo uma vez por hora. A pasta aparece como **Em alteração contínua**, com o horário da
  próxima cópia; o histórico registra o início e o fim. **Sincronizar** continua copiando na hora.
- Automático, sem ajuste: alterações ocasionais (salvamentos de documentos) e picos curtos seguem como
  antes, e a primeira cópia de uma pasta nunca espera. Nada é descartado nem apagado por causa da espera
  (ARCHITECTURE D28).
- Testes: regra do detector (pico curto, salvamentos ocasionais, fluxo contínuo, conferência periódica,
  relógio voltando) e integração com imagem de disco (fluxo contínuo reconhecido; ao parar, tudo chega ao
  dispositivo).
- Instalador: janela do DMG na identidade nova (tela clara, linhas finas, seta metálica e a legenda
  "Arraste o Mirror para Aplicativos").
- Código: removidos componentes de interface que ficaram sem uso após o redesenho (`SectionHeader`,
  `WorkspaceHeading`, `AttentionBanner`, `SnapshotStatusSymbol`); a compilação não tem mais avisos (o
  renderizador de telas de desenvolvimento deixou de usar a captura de janela obsoleta).
- Instalador: o disco do DMG volta a mostrar o ícone do Mirror. O Finder descartava o ícone do volume ao
  gravar o layout da janela (já acontecia na 1.3.5); agora ele é reaplicado e conferido.
- `make-dmg.sh`: a conferência do conteúdo do app não depende mais do idioma do Terminal (a ordenação
  em português punha `_CodeSignature` antes das letras e recusava um app correto).
- Código aberto sob a licença MIT (`LICENSE`).
- README reescrito para quem baixa pelo GitHub: download, liberação na primeira abertura, conferência do
  SHA-256, interface, garantias e privacidade.

## 1.4.3 — 2026-12-16

- Pastas: cada pasta fica numa linha compacta (tamanho, arquivos e destino). Ao abrir, aparece só um
  resumo (origem, destino, última sincronização, itens ignorados) e as ações principais; o restante foi
  para o menu **Mais**. A lista de arquivos da origem abre numa janela própria. A abertura mede a altura
  do conteúdo e cresce suavemente, sem saltos.
- Dispositivo: mostra só o dispositivo escolhido (conexão, espaço, configuração e detalhes técnicos
  recolhidos). Saem da página a lista de pastas e os outros dispositivos; **Trocar dispositivo** abre a
  escolha numa janela, e **Remover seleção…** fica no menu **⋯**.
- Ajustes organizados em cartões.
- Espaçamentos revistos: margem de página única (28 pt), distância entre blocos padronizada, cartões
  com cantos e bordas iguais em todas as páginas; linhas da Atividade alinhadas à margem.

## 1.4.2 — 2026-12-16

- Correção: durante uma sincronização de alterações, a barra da Visão geral parecia travar em cerca de 1/3.
  O trecho que indica atividade era recortado numa área de 28% da largura. Agora ele percorre a barra
  inteira, indo e voltando suavemente.
- Cores de estado suaves, dentro da identidade: verde para concluído (inclusive o fim da barra de
  progresso), amarelo para ajustes e atenção, vermelho para erros. Avisos, marcadores, contador da aba
  Pastas, histórico e botões de remoção seguem o mesmo código. A forma do marcador continua indicando o
  estado sem depender da cor.
- Movimento: a seleção da barra lateral desliza entre as abas, as páginas entram com uma transição curta,
  e botões, linhas, atalhos e o dispositivo do rodapé reagem ao ponteiro. A abertura das pastas usa uma
  mola suave com o conteúdo surgindo logo depois, e a lista não rola sozinha ao abrir uma pasta.
- Barra lateral: logotipo pequeno (só o símbolo) no topo, com uma linha separando a navegação; linha
  fina sob o topo da janela.

## 1.4.1 — 2026-12-16

- Topo da janela limpo: saem o texto de estado e o botão de tema. O tema continua em **Ajustes › Tema da
  interface**.
- Barra lateral sem o logotipo acima de **Monitoramento**. O logotipo continua no ícone, na primeira
  configuração e em **Ajustes › Sobre**.
- Pastas em uma única coluna: só a lista aparece. Clicar em uma pasta abre os detalhes logo abaixo dela, e
  clicar de novo fecha. **Ver pasta**, nos avisos da Visão geral, abre a pasta indicada e rola até ela.

## 1.4.0 — 2026-12-16 (nova identidade visual)

- Novo logotipo e novo ícone do app: duas faixas de vidro cruzadas sobre um laço horizontal, com luz no
  centro. O ícone é desenhado por `scripts/make-icon.swift` (vetorial, sem arquivos externos). A geometria
  é a mesma da marca usada na interface (`MarkGeometry`).
- Interface refeita a partir do conceito “Essencial” (07): monocromática, com linhas finas, ícones de traço
  próprios e progresso metálico, nos modos claro e escuro. A barra lateral tem logotipo, grupos
  Monitoramento e Sistema e o dispositivo no rodapé. O topo da janela mostra o estado e o botão de tema.
- Visão geral: caminho Mac → dispositivo com número grande, barra e medidas. O percentual aparece só
  quando o total é conhecido (primeira cópia). Numa sincronização de alterações, aparecem os arquivos
  copiados na etapa e o progresso do arquivo atual. Velocidade e tempo restante são medidos pela interface
  a partir do progresso que o serviço já publica.
- Pastas em duas colunas: lista com progresso por pasta e detalhes da selecionada, incluindo a atividade
  recente da pasta.
- Dispositivo: painéis de armazenamento e de identidade, pastas neste dispositivo e opções.
- Atividade e Ajustes no mesmo padrão de linhas e títulos. As ações saíram da barra de ferramentas e foram
  para o topo de cada página. **Sincronizar agora** continua em ⌘R.
- Estado sem cor: marcador preenchido, vazado ou em losango, com negrito para o que precisa de você.
- Motor: só dados de leitura novos no estado publicado, sem mudança de comportamento:
  `ProgressSnapshot.bytesInFlight` (bytes já gravados do arquivo atual) e `StorageSummary.firstCopies`
  (progresso estimado da primeira cópia de cada pasta). Regras de apresentação em
  `MirrorPresentation/Overview.swift`, cobertas por `OverviewTests`.
- Fundo da janela de instalação em tons neutros.

## 1.3.5 — 2026-12-11 (limpeza)

Sem mudança de comportamento.

- Código sem uso removido: sete membros do motor que nada chamava, dois componentes de interface e uma pasta vazia.
- A tradução da escolha de local da cópia para o destino planejado pelo motor existia duplicada nas duas telas de destino. Agora fica num único lugar (`DestinationOption`, no módulo de apresentação), coberta por testes novos.
- Documentação enxuta: README reescrito; relatórios de versões antigas e o roteiro de etapas concluídas removidos (continuam no histórico do Git); a decisão sobre o espelho direto na raiz entrou na arquitetura (D27); medições de desempenho em `docs/development/PERFORMANCE.md`.

## 1.3.4 — 2026-12-11

- Estado atual em destaque com detalhes de transferência, armazenamento e pendências recolhidos.
- Caminhos e dados técnicos sob demanda. Ações secundárias de dispositivo no menu e notificações agrupadas, sem som.

## 1.3.3 — 2026-12-11

- A etapa Destino aparece na janela principal, com as opções de pasta nova, raiz e pasta existente.

## 1.3.2 — 2026-12-11

- Clicar novamente em um dispositivo marcado desmarca a escolha e desabilita **Continuar**. Se ele ficar indisponível antes da confirmação, é preciso selecioná-lo novamente.

## 1.3.1 — 2026-12-11

- As ações principais da configuração têm contraste explícito nos modos claro e escuro, inclusive quando desabilitadas.
- A interface deixa de exibir o progresso anterior quando o serviço para de responder e aguarda um estado atualizado.

## 1.3.0 — 2026-12-11

- Identidade visual clara e escura com barra lateral, indicador central de sincronização e histórico agrupado por data.
- Configuração em três etapas. A lista mostra capacidade, uso e disponibilidade. Selecionar um dispositivo habilita **Continuar**, seguido pela confirmação de uso.
- Imagens de disco e volumes somente leitura ficam em uma seção separada. Os caminhos completos continuam disponíveis nos detalhes de cada pasta.

## 1.2.5 — 2026-12-11

- A aba Dispositivos apresenta a seleção diretamente na lista, alinhada ao título. Os estados vazios de Pastas e Atividade seguem a mesma margem.

## 1.2.4 — 2026-12-11

- A aba Dispositivos mostra as ações de trocar o destino e remover a seleção junto ao dispositivo atual, inclusive quando está desconectado.
- O instalador abre com uma janela própria no Finder, com os ícones do Mirror e de Aplicativos alinhados a uma seta.
- Cabeçalhos e margens mais consistentes nas cinco abas, com navegação mais compacta e conteúdo alinhado à esquerda.
- Listas mais enxutas e formulários de destino mais curtos, com ações fixas no rodapé.

## 1.2.3 — 2026-12-11 (interface mais simples)

Somente interface. Motor, formato de configuração e proteções inalterados.

- **Visão geral:** itens que precisam de atenção aparecem logo abaixo do estado (antes ficavam no fim da página, fora da vista). A fileira de métricas virou uma linha sob o estado: última sincronização e alterações na fila. Dispositivo e pastas são duas seções, cada uma com **Gerenciar**. Saíram "Selecionado para espelhamento", a contagem de arquivos registrados e a nota de rodapé das estimativas, que virou dica sobre a barra de espaço (os valores estimados continuam marcados com ≈).
- **Pastas:** uma linha por pasta com destino, arquivos e tamanho. Um só **Detalhes** reúne caminhos, itens ignorados e a prévia dos arquivos da origem (antes eram dois expansores).
- **Local da cópia:** opções em rádio sempre fiéis à escolha atual: **Nova pasta no dispositivo (recomendado)**, **Raiz do dispositivo, sem criar pasta** e a pasta escolhida. **Escolher pasta existente…** e **Mais opções** substituem o expansor "Outro local", que repetia uma opção.
- **Barra lateral:** sem título de seção e sem o rodapé "Espelhamento local"; o estado no rodapé abre a Visão geral.

## 1.2.2 — 2026-12-11

- A ejeção normal do destino exige pausa global e que a transferência tenha terminado. O Mirror avisa quando recusa a ejeção. A pausa permanece após reconectar.

## 1.2.1 — 2026-12-11

- A aba Pastas mostra uma prévia expansível dos arquivos na origem, com caminhos relativos, atualização manual e acesso pelo Finder.

## 1.2.0 — 2026-12-11

- Configuração em ordem de dispositivo, origem e local da cópia, com a lista de dispositivos na Visão geral.
- Criação de pasta exclusiva com nome escolhido e modo de raiz direta com registro de propriedade e proteção contra conflitos.
- Filtros, caminhos e controles avançados recolhidos nas outras abas.

## 1.1.1 — 2026-12-10 (origem primeiro e ícone)

- Início orienta **Adicionar pasta de origem**, inclusive sem dispositivo selecionado. Sem origem configurada, a tela não sugere uma falha de conexão.
- Após adicionar a origem, a orientação passa a escolher e autorizar o destino. Sidebar e barra de menus acompanham a mesma etapa; estados reais de erro e de desconexão de um espelho configurado continuam visíveis.
- Adição de origens liberada na aba Pastas antes de escolher o dispositivo; caminho existente do serviço salva a origem e mantém autorização individual posterior.
- Com dispositivo configurado mas ausente, a seleção da origem abre o planejamento do destino e aguarda reconexão; evita tentar adicionar silenciosamente em outro lugar.
- Formulários replanejam ao conectar/desconectar e desabilitam o seletor do destino ausente.
- Novo ícone vetorial AppKit, com duas superfícies sobrepostas em branco e azul sobre base azul profunda. Todas as representações de 16 a 1024 px geradas localmente; sem fontes ou recursos externos.
- Testes novos verificam orientação inicial sem esconder falhas, persistência da origem sem dispositivo e autorização obrigatória ao escolher o destino depois da origem.
- Motor, formato de configuração e testes anteriores preservados. Relatório: INTERFACE-1.1.1.

## 1.1.0 — 2026-12-10 (reformulação da interface)

- Área Dispositivos própria: seleção, conexão, autorização de pastas, armazenamento e pasta padrão.
- Visão geral centrada no estado do serviço, com progresso do arquivo atual, última passada e associações compactas.
- Primeira abertura com ação direta para escolher o dispositivo, sem modal automático.
- Pastas com relação Mac → destino, caminhos expansíveis e autorização na linha.
- Histórico com detalhes sob demanda, filtros adaptáveis e descarte de consultas obsoletas.
- Formulários de destino roláveis com confirmação fixa; consentimentos de segurança preservados.
- Barra de armazenamento com geometria limitada à capacidade; valores continuam estimados pelo motor.
- Removido pulso contínuo; preservadas frequência de snapshots, otimização de janela oculta e App Nap.
- Regras puras de apresentação em módulo pequeno e testável. Nenhuma mudança no núcleo ou formato de configuração.
- Build interrompe em erro de compilação, impedindo empacotamento de binário antigo.
- Auditoria independente em AUDIT-6; evidências e limitações em INTERFACE-1.1.0.

## 1.0.6 — 2026-12-10 (autorização por dispositivo)

Revisão da 1.0.5 antes da instalação. Princípio: cada dispositivo e cada diretório são gerenciados
somente com autorização explícita.

### Correções
- **Trocar de dispositivo não copia mais pastas sozinho.**
  - Na 1.0.5, ao escolher outro dispositivo, todas as pastas configuradas começavam a ser copiadas para
    ele (em `Mirror/<nome>`).
  - Agora cada pasta fica **Aguardando autorização** naquele dispositivo até você escolher onde a cópia
    fica. Nada é gravado para ela antes disso, nem no marcador do dispositivo.
  - Pastas já autorizadas antes naquele dispositivo (registradas no marcador dele por esta configuração)
    voltam aos mesmos lugares.
  - Conectar um dispositivo continua sem efeito algum: só o dispositivo escolhido (UUID + token) é
    usado.
- **Adoção de pasta com arquivos mais explícita.**
  - A tela diz quantos itens existem e que o Mirror passará a gerenciar a pasta.
  - Ela avisa que arquivos que não existem na origem poderão ser excluídos, sempre após confirmação.
  - O consentimento é uma declaração explícita, e o botão vira **Gerenciar esta pasta**.
  - **Usar uma subpasta exclusiva (recomendado)** aparece como botão.
  - "Usar esta pasta mesmo assim", para um destino substituído fora do app, agora pede confirmação.
- **Espaço durante a primeira cópia.**
  - O que já foi copiado conta como Mirror: total por trabalho concluído ou interrompido, mais o arquivo
    em andamento. Antes, contava como "outros".
  - A Visão geral mostra: usado pelo Mirror, outros arquivos, livre agora, falta copiar e livre após
    concluir. Valores estimados são marcados com ≈.
  - Nenhuma varredura nova.

### Desenvolvimento
- Renderizador de telas (só em depuração): telas novas de destino, autorização e espaço.
- As preferências do renderizador ficam numa pasta temporária, nunca em `~/Library/Preferences`.
- Caminhos e UUID de exemplo fictícios.
- **Privacidade do pacote:** `build-app.sh` remove o mapa de depuração do executável (`strip -S`) antes
  de assinar. O mapa continha caminhos absolutos da máquina de compilação (`/Users/<nome>/…`). Código e
  comportamento não mudam.
- `.gitignore` ampliado: dados reais (configuração, banco, logs, preferências), certificados, chaves e
  arquivos de editor nunca entram no repositório.
- Documentação sem referências ao dispositivo e ao hardware pessoais do desenvolvedor.

### Testes
- `perDeviceAuthorization`: outros dispositivos conectados ficam intocados, inclusive um pen-drive com
  uma pasta "Mirror". Trocar de dispositivo não copia nada. A autorização é por pasta, e voltar ao
  dispositivo anterior restaura as associações.
- `storageDuringFirstCopy`: primeira cópia interrompida e retomada, com os valores de espaço conferidos.

## 1.0.5 — 2026-12-10 (destinos personalizados)

O Mirror passa a gerenciar cada pasta exatamente onde o usuário determinar, e somente ali. Diagnóstico,
riscos e decisões em `docs/reports/AUDIT-5.md`.

### Funcionalidades
- **Escolha do destino ao adicionar pastas**:
  - dentro da pasta `Mirror` (recomendado e padrão);
  - na raiz do dispositivo (`/Volumes/SSD/Projetos`);
  - em qualquer pasta escolhida ou criada pelo seletor nativo, numa subpasta ou diretamente nela.
  O caminho final, o tamanho estimado e o espaço livre aparecem antes da primeira cópia.
- **Pasta padrão** para novas cópias (Ajustes › Dispositivo de destino) e destino próprio por pasta.
- **Alterar destino…** (menu da pasta):
  - mostra o caminho atual, o novo e o espaço;
  - a cópia anterior é preservada, nunca movida nem apagada;
  - em APFS, a cópia anterior pode ser reaproveitada sem copiar de novo (`clonefile`).
- **Espaço no dispositivo** na Visão geral: cópias do Mirror, outros arquivos e espaço livre, mais o
  tamanho das pastas no Mac e o que falta copiar. Os valores estimados são marcados com ≈. Não há
  varreduras extras: os números vêm das passadas completas.

### Segurança
- Cada trabalho só pode alterar a pasta da sua associação (`managedPath`), mais os temporários em
  `Mirror/.mirror`. A pasta da associação em si nunca é apagada nem movida.
- Destinos recusados ao configurar e de novo antes de cada trabalho:
  - a raiz inteira, a pasta `Mirror` em si, `.mirror`, pastas ocultas ou de sistema;
  - destinos iguais, contidos ou que contêm o de outra associação (sem distinção de maiúsculas, com
    normalização Unicode);
  - caminhos que passam por links;
  - nomes que o formato não aceita (adaptados automaticamente no nome sugerido).
- Pasta com arquivos nunca é adotada sem consentimento.
  - O padrão é sugerir uma subpasta exclusiva.
  - Com consentimento, toda exclusão nela espera confirmação.
- Pasta de destino apagada e recriada, ou substituída, fora do app, com conteúdo: nada é feito nela até
  o usuário decidir ("Usar esta pasta mesmo assim" ou "Alterar destino…").
- Pastas intermediárias nunca são criadas: se a pasta-mãe sumir, a pasta da associação fica com o aviso
  "pasta de destino não encontrada".
- Com uma pasta padrão definida, adicionar pastas exige o dispositivo conectado. A cópia nunca vai para
  outro lugar que não o escolhido.

### Compatibilidade
- Configurações e marcadores da 1.0.4 continuam válidos sem migração de arquivos: mesmas pastas, mesmos
  caminhos, nenhuma renomeação nem nova cópia. Na primeira passada, a identidade da pasta existente é
  apenas registrada.

### Testes
- 19 testes novos: 13 de regras e motor, 6 de serviço com imagens APFS/exFAT. Eles incluem a prova de que
  nada fora das pastas autorizadas muda (impressão digital do dispositivo inteiro) e a atualização a
  partir da 1.0.4.
- Roteiro físico ampliado: M15 (destinos personalizados) e M16 (mudar destino e remover).

## 1.0.4 — 2026-12-10 (consolidação e distribuição)

Nenhuma funcionalidade nova. Duas correções de segurança de dispositivo, mensagens de estado, instalador
DMG e documentação. Diagnóstico completo em `docs/reports/AUDIT-4.md`.

### Correções
- **Ejeção com cópia em andamento podia falhar ("disco em uso").**
  - Antes, o app só percebia a ejeção pela notificação do Finder, que chega depois do pedido, e a cópia
    mantinha o volume ocupado. Reproduzido com `diskutil unmount` numa imagem de disco: a desmontagem
    falhava.
  - Agora o app recebe do macOS (Disk Arbitration) o aviso **antes** de qualquer ejeção não forçada,
    venha ela do Finder, do Utilitário de Disco, do `diskutil` ou de outro app. Ele cancela a cópia (a
    versão anterior do arquivo continua intacta), espera no máximo 5 s e **sempre libera** o
    dispositivo. Medido: 0,3 s com uma cópia de 1 GB em andamento.
  - Nenhum processo, agente ou serviço adicional.
- **Identidade do dispositivo reconferida imediatamente antes de cada substituição, movimento e
  exclusão.**
  - Antes, o marcador era conferido no início de cada trabalho. Outro disco ligado na mesma porta
    durante um trabalho poderia herdar o mesmo número de dispositivo e o mesmo caminho de montagem.
  - Custo: uma leitura do marcador por operação.

### Estados
- **Dispositivo ejetado**: "A sincronização será retomada quando ele for reconectado." Fica registrado
  no histórico como "… ejetado", não como erro nem como desconexão.
- **Dispositivo desconectado** substitui "Aguardando dispositivo" como título quando o dispositivo está
  ausente.

### Arquitetura
- Regra permanente registrada (ARCHITECTURE §1, CLAUDE.md): *a indisponibilidade de um dispositivo ou
  diretório jamais é interpretada como ausência legítima de seus arquivos.*
- D11 revista: Disk Arbitration usado só para aprovar desmontagens. Novas D20 (ejeção percebida antes
  da desmontagem) e D21 (identidade antes de cada operação destrutiva).

### Distribuição
- `scripts/make-dmg.sh` → `dist/Mirror-<versão>.dmg`, com o app, um atalho para Aplicativos e o ícone
  do volume. Ele verifica:
  - a assinatura, a arquitetura arm64, o conteúdo exato e as dependências do sistema;
  - a ausência de ferramentas de desenvolvimento;
  - a integridade e a montagem do DMG;
  - que o app dentro do DMG tem o **mesmo CDHash** do `build/Mirror.app` validado.
- GUIA reescrito para a instalação pelo DMG, com: ejeção, desconexão, uso do SSD em outro computador,
  desligamento, interrupções, atualização e desinstalação.
- BUILD.md: assinatura estável e permissões do macOS (requisitos, custos, limitações).

### Testes
- Novos: `identityCheckedBeforeDestructiveOps` e `ejectDuringLargeReplace`. Este usa uma imagem de 1,4 GB
  e o serviço real; com a aprovação desligada, ele falha, como esperado.
- Os testes de serviço guardam as preferências em um arquivo dentro da pasta temporária de cada teste.
  Nada mais é gravado em `~/Library/Preferences`: a limpeza da 1.0.3 não bastava, porque o `cfprefsd`
  regravava os arquivos.
- Roteiro de homologação ampliado para M1–M14: desligamento e reinício, uso do SSD em outro computador,
  instalação e atualização pelo DMG.

## 1.0.3 — 2026-12-10 (preparação para homologação física)

Nenhuma funcionalidade nova; nenhum mecanismo de segurança alterado.

### Correções
- **Alterações podiam ficar fora do espelho por até 1 hora com o estado "Tudo sincronizado"** (defeito
  presente desde a 1.0.0, encontrado medindo o app real). Quando uma nova tentativa de um item pendente
  começava enquanto outra alteração ainda aguardava seus 2 s de silêncio, o trabalho de nova tentativa
  retirava da fila **todas** as alterações aguardando, inclusive as de outras pastas que ele não ia
  processar. Elas só voltavam com uma nova alteração no mesmo diretório ou na reconciliação periódica.
  Agora um trabalho retira da fila só o que ele cobre. A origem nunca foi afetada e nada foi apagado
  indevidamente; o efeito era atraso silencioso. Teste de serviço novo (falha sem a correção, passa com ela).
- **Arquivo salvo repetidamente demorava a chegar ao espelho.** Cada vez que um arquivo era encontrado
  "salvo há menos de 2 s" contava como tentativa falha, e o intervalo crescia (3 s … 30 min). Depois de uma
  sessão de edição, a última versão podia esperar de 10 a 30 min (medido no app real: 134 arquivos ainda
  diferentes 450 s após o fim das alterações). Agora a nova tentativa é marcada para o instante em que o
  arquivo completa 2 s sem mudar; o intervalo crescente fica só para o caso em que o arquivo mudou
  **durante** a cópia. A regra de estabilidade e a preservação da cópia anterior não mudaram.

- **App Nap (preventivo):** o app declara atividade ao sistema também enquanto há alterações aguardando o
  intervalo de silêncio ou uma nova tentativa nos próximos 2 min, não só durante a cópia — sem janela
  visível, o macOS pode atrasar temporizadores em minutos. Sem nada pendente, o app pode "cochilar"
  normalmente; um evento de arquivo o acorda. Medida preventiva: o atraso medido tinha outra causa (acima).

### Otimização (O-1)
- Com todas as janelas fechadas, minimizadas, ocultadas ou cobertas: o serviço não reconstrói mais o estado
  da interface 4×/s durante cópias; as telas não são recalculadas (o estado mais recente é aplicado assim
  que uma janela aparece); o ícone da barra de menus é atualizado no máximo a cada 2 s; a lista de
  Atividade não se recarrega. O sinal de vida a cada 30 s continua (detecção de "não está respondendo"
  inalterada). O motor não depende da interface. Medido no app real sob carga: CPU da interface de
  0,4–18 s para 0,10–0,15 s por 2 min (PERFORMANCE.md).

### Instalação
- `MIRROR_SIGN_IDENTITY` permite assinar com um certificado próprio e estável (permissões do macOS
  preservadas entre atualizações). Padrão continua *ad hoc*.
- Guia de instalação, uso e homologação física: `docs/GUIA.md`.

### Testes
- Novos: `retryJobKeepsPendingEvents` (serviço real em imagem de disco), `remainingDirtyRule`,
  `recentlySavedRetryDoesNotEscalate`, `activityWhilePending`; A-07 ajustado (conferir a data não conta
  como tentativa).
- Novo teste opcional de medição `interfaceCost` (Benchmarks).
- Os testes com imagens de disco não deixam mais arquivos de preferências vazios em `~/Library/Preferences`.

## 1.0.2 — 2026-12-10 (homologação)

Somente confiabilidade; nenhuma funcionalidade nova, nenhuma mudança visual além de mensagens de estado.
Diagnóstico e resultados em `docs/reports/AUDIT-3.md`.

### Decisões
- **A-16 é decisão de produto (D16):** o Mirror é um aplicativo convencional. Sem LaunchAgent, LaunchDaemon,
  processo auxiliar ou supervisor. Início na sessão só por `SMAppService.mainApp`. Após um encerramento
  inesperado, nada o reabre; na próxima abertura ele reconcilia tudo.

### Correções
- E/S de dispositivo feita pela fila de controle passa por um portão com espera limitada (30 s): um disco que
  não responde não paralisa mais eventos, agendamento, monitor de saúde, cancelamento nem o encerramento do
  app. Estado novo "Um disco conectado ao Mac não está respondendo"; recuperação automática quando a chamada
  retorna (C-01).
- No máximo um trabalho abandonado por vez: travamentos repetidos não acumulam threads (C-02).
- `stop()` (encerrar o app) nunca espera sem limite (C-01).
- Arquivos que nunca param de mudar: removida a cópia "sem estabilidade" da 1.0.1 (A-07). Uma cópia só é
  instalada se o arquivo estava estável antes e não mudou durante a cópia, agora conferindo também o `ctime`;
  a origem é reconferida a cada 64 MiB e a cópia é interrompida cedo se mudou; arquivos grandes respeitam o
  horário da próxima tentativa; novas tentativas até 30 min; "precisa de atenção" só após 6 h, com explicação
  (C-03).
- Configuração restaurada da cópia de segurança: o arquivo ilegível é preservado
  (`config.unreadable-<data>.json`) e não sobrescreve mais o backup bom; as pastas entram em revisão —
  qualquer exclusão aguarda confirmação até uma reconciliação completa não precisar excluir nada ou o
  usuário confirmar (C-04).
- Barreira de exclusões em massa: o tamanho do espelho passa a incluir os arquivos das pastas a excluir; não
  depende mais do histórico local (antes, sem histórico, a exclusão de uma pasta inteira de até 1.000
  arquivos não era retida) (C-05).
- Banco recriado: nenhuma pasta é anunciada como "primeira cópia".
- Verificação de integridade por pasta (uma pasta indisponível não bloqueia as outras); retomada pelo
  caminho do último arquivo, gravada no banco a cada 30 s; eventos de arquivo pedem que ela ceda a vez ao fim
  do arquivo atual; reparo que falha marca a cópia como diferente (data 01/01/1980), para que a
  sincronização comum a recopie e só registre "sincronizado" quando a cópia acontecer de fato (C-06).
- Detecção dirigida de reescritas com mesmo tamanho e data: em APFS/HFS+, arquivos cuja origem mudou (`ctime`)
  depois da cópia têm o conteúdo comparado (SHA-256) na reconciliação; limitada a 2.000 arquivos / 4 GiB
  por trabalho (C-07).
- Ciclo de vida: App Nap impedido só durante trabalhos; pedido de encerramento vindo de outro processo
  (Monitor de Atividade, Dock, script) é atendido sem pergunta; o serviço é parado de forma ordenada mesmo
  quando o app iniciou oculto e o menu nunca foi aberto (C-08).
- Temporário do marcador fora de `.mirror/tmp`; limpeza de temporários só pelo worker (C-09).

### Testes
- 17 novos testes (14 de regressão em pastas temporárias; 3 de serviço com imagens de disco: disco que não
  responde, trabalho preso, configuração restaurada), 2 testes antigos reescritos para o novo comportamento
  (A-07, A-10) e o teste de configuração ampliado (arquivo danificado preservado, backup bom mantido).
- A bateria adversarial longa (40 × 150) acusou, na semente 121, cópias aparecendo sob uma pasta ilegível.
  Causa: uma pasta-mãe renomeada na origem é renomeada no espelho, levando junto as cópias antigas da
  subpasta ilegível — nada lido dela, nada apagado. Comportamento correto (preserva cópias); o invariante
  da simulação foi refinado e um teste determinístico novo fixa o comportamento (18 testes novos no total).

## 1.0.1 — 2026-12-09 (homologação)

Somente confiabilidade; nenhuma funcionalidade nova. Detalhes em `docs/reports/AUDIT-2.md`.

### Correções
- Cópia só é instalada se a confirmação de gravação no dispositivo tiver sucesso; exFAT/FAT32 usam descarga completa (A-01, A-11).
- Identidade do dispositivo reconferida pelo token do marcador no início de cada trabalho, antes das exclusões e antes de reparos (A-02).
- Dispositivo revalidado periodicamente quando não está pronto; raiz conferida quando está (A-03).
- Verificação de integridade: sem laço diante de falha do dispositivo; cópia ilegível conta como divergência; mensagens distinguem substituídas, pendentes e não verificadas; retomada após interrupção; progresso também na leitura do dispositivo (A-04, A-05, A-10).
- Pendências sob áreas ilegíveis não são mais registradas como "sincronizado" (A-06).
- Arquivos alterados continuamente são copiados após 3 tentativas, desde que não mudem durante a cópia (A-07).
- Movimentação de arquivo grande exige conteúdo idêntico (SHA-256) (A-08).
- Exclusões grandes informam progresso e respeitam cancelamento (A-09).
- Outro volume montado dentro de uma pasta de origem não é espelhado (A-12).
- Banco de dados local danificado é preservado à parte e recriado (A-13).
- Interface indica "O Mirror não está respondendo" se o serviço parar de publicar estado; avisos de inicialização agora aparecem na Visão geral (A-14).
- Volumes de rede descartados antes de qualquer consulta (A-15).
- FAT32: mudança de horário de verão não provoca recópia (A-17); datas de pastas ajustadas só dentro do espelho (A-18); item já ausente conta como excluído (A-19); classificação de raiz ausente (A-20); falha ao salvar configuração registrada (A-21); eventos em pasta ancestral marcam todas as pastas monitoradas (A-22).
- Encontrado pela simulação adversarial: o motor ignorava as exclusões quando um escopo apontava para dentro de uma área excluída (o serviço filtrava, o motor não). Corrigido no motor.
- Temporários órfãos removidos em toda passada completa, não só na reconexão.
- Renomeação de pasta só é deduzida quando ao menos um arquivo coincide; pastas sem relação contendo apenas uma subpasta homônima não são mais pareadas (A-30).
- Abertura ao iniciar a sessão fica só na barra de menus também após encerrar e reabrir a sessão sem reiniciar (A-29).

### Testes
- Simulação adversarial aleatória com injeção de falhas, interrupções, eventos perdidos/duplicados/fora de ordem, áreas ilegíveis e adulteração do espelho; verificação por SHA-256.
- Regressões para cada achado da auditoria.
- Testes com imagens de disco: notificações perdidas, marcador ilegível, verificação sem laço, volume montado dentro da origem, sessão caótica com duas pastas.

## 1.0.0 — 2026-12-09

Primeira versão.

### Funcionalidades
- Espelho unidirecional de várias pastas do Mac para um dispositivo externo (APFS, HFS+, exFAT, FAT32).
- Reconhecimento do dispositivo por UUID do volume + token do marcador; dispositivo com o mesmo nome nunca recebe operações.
- Primeira clonagem, atualização em tempo real (FSEvents, agrupamento de 2–10 s) e reconciliação periódica (padrão 60 min).
- Cópia segura: temporário + barreira de gravação + `rename` atômico; uma cópia íntegra nunca é trocada por uma parcial.
- Detecção de renomeações de pastas e movimentação de arquivos grandes (sem recópia).
- Proteções: subpasta ilegível nunca vira exclusão; barreira de exclusões em massa com confirmação; origem substituída exige confirmação; arquivos da nuvem não baixados são preservados e nunca baixados.
- Recuperação automática: pendências com novas tentativas progressivas, desconexão/reconexão, repouso, reinício, dispositivo cheio ou somente leitura, monitor de saúde.
- Verificação de integridade semanal opcional (SHA-256) com reparo.
- Interface em português: Visão geral, Pastas (com exclusões por padrão), Atividade (filtros, detalhes, exportação CSV/TXT e log técnico), Ajustes, barra de menus.
- Abertura no login, funcionamento em segundo plano, notificações limitadas (no máximo 1/hora por assunto).

### Decisões técnicas
- SwiftPM sem Xcode; `.app` montado por `scripts/build-app.sh` com assinatura ad hoc.
- Motor próprio em vez do `rsync` do sistema (openrsync apagou cópias quando uma subpasta da origem ficou ilegível — ARCHITECTURE §5).
- NSWorkspace em vez de Disk Arbitration (suficiente e sem privilégios).
- Swift Testing (XCTest indisponível sem Xcode).

### Auditoria
- Sete defeitos corrigidos antes da entrega (docs/reports/AUDIT.md).
