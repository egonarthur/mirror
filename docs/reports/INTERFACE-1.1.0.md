# Mirror 1.1.0 — interface, validação e entrega

10 de dezembro de 2026. Reformulação implementada em SwiftUI/AppKit. Auditoria independente: [AUDIT-6](AUDIT-6.md). O núcleo e os 128 testes anteriores permanecem sem alterações, verificado por diff contra o commit 82cf82c. Não houve migração de configuração, commit, push, publicação ou instalação.

## Decisões e resultado

| Área | Problema anterior | Resultado |
|---|---|---|
| Navegação | Gerenciamento de dispositivo dentro de Ajustes | Sidebar nativa com Visão geral, Dispositivos, Pastas, Atividade e Ajustes |
| Primeira abertura | Modal imediato | Ação direta na janela: dispositivo → pastas → destinos, sem apresentação adicional |
| Visão geral | Cards equivalentes para dispositivo e métricas | Estado dominante, resumo compacto, armazenamento integrado e associações em linhas |
| Dispositivos | Conexão confundida com possibilidade de copiar | Conexão, seleção e autorização por pasta explicitadas; outros volumes não recebem cópias |
| Pastas | Dois caminhos longos, difíceis de relacionar | Origem no Mac → destino relativo no dispositivo; caminhos completos expansíveis; autorização na linha |
| Histórico | Inspetor vazio ocupando 300 pt e filtros apertados | Lista por dia; detalhes em janela modal sob demanda; filtros com alternativa vertical |
| Formulários | Conteúdo e confirmações competindo por altura | Conteúdo rolável e confirmação fixa; todos os consentimentos anteriores mantidos |
| Estados | Última data podia parecer garantia de sincronização completa | “Última passada” com explicação; estado geral e percentuais vêm do snapshot; percentual identificado como do arquivo atual |
| Movimento | Pulso contínuo do símbolo | Símbolos estáticos e atualizações por mudanças reais do motor |

A direção privilegia tipografia do sistema, SF Symbols, componentes e controles nativos, separadores e cores semânticas. Verde fica restrito aos estados confirmados pelo serviço; desconexão/ejeção são espera. Não há gradientes decorativos, gráficos sem função ou novo framework.

As regras puras de apresentação ocupam um pequeno módulo `MirrorPresentation`: rótulos de conexão, caminhos curtos, disponibilidade do comando sincronizar e geometria de armazenamento. Ele não mantém estado operacional nem consulta o disco. `AppModel` continua sendo a ponte para snapshots e comandos. Não foi criado um segundo motor ou sistema de estados.

## Preservação e correções técnicas

- Nenhuma mudança em `sources/mirror-core` ou nos testes existentes: identidade, autorização, guardas, exclusões, atomicidade, estabilidade da origem, integridade, reconciliação, retry, ejeção e encerramento permanecem com a implementação anterior.
- Sem novos timers, varreduras, agentes, dependências ou processos de produção. Atualizações de progresso e suspensão de recomputação com janela oculta continuam nos caminhos existentes.
- Histórico descarta respostas de filtros/requisições antigos e evita atualização periódica sobreposta enquanto uma consulta está em curso.
- A geometria da barra de armazenamento é limitada à capacidade, mesmo quando suas estimativas vêm de instantes diferentes. Os números não são alterados para parecerem consistentes.
- Abrir um item no Finder não faz mais uma sondagem síncrona `fileExists` na thread da interface.
- `build-app.sh` agora encerra se `swift build` falhar, impedindo uso silencioso de executável antigo.
- Documentação de uso corrigida: dispositivos e pasta padrão saíram de Ajustes; a garantia de isolamento agora inclui destinos personalizados, em vez de prometer que tudo está dentro de Mirror.

## Capturas e inspeção visual

Foram geradas **118 capturas finais**, inspecionadas em pranchas e com abertura individual dos cenários críticos. As capturas e os registros brutos ficam **fora do repositório**, guardados localmente pelo desenvolvedor, para manter o repositório leve e sem resíduos de testes. Qualquer tela pode ser renderizada de novo com `.build/debug/Mirror --render-screens <diretorio>` (ver TESTING.md). Cenários inspecionados (claro e escuro):

| Situação | Claro | Escuro |
|---|---|---|
| Tudo sincronizado | ✓ | ✓ |
| Primeira abertura compacta | ✓ | ✓ |
| Primeira cópia | ✓ | ✓ |
| Nomes longos em janela compacta | ✓ | ✓ |
| Múltiplos dispositivos | ✓ | ✓ |
| Falta de espaço | ✓ | ✓ |
| Autorizar associação | ✓ | ✓ |
| Pasta ocupada, sem consentimento | ✓ | ✓ |
| Atividade compacta | ✓ | ✓ |

Também renderizados: sem pastas, sem atividade, sem dispositivo, pausa, desconexão, ejeção, reconexão/preparação, espera por arquivo, conclusão parcial, atenção, destinos padrão/raiz/personalizado, conflito, falta de espaço estimada e troca de destino.

Conteúdo principal em 980 × 680 e 760 × 520 pontos; a captura inclui também a barra de título nativa. Há captura alta de Dispositivos para inspecionar volumes abaixo da dobra, além dos formulários nas suas dimensões próprias. Rolagem vertical em conteúdo longo é intencional; não se tenta comprimir toda a aplicação em uma tela.

O renderizador sai antes da criação do modelo de produção. Usa somente snapshots fictícios, caminhos fictícios e preferências em domínio absoluto temporário, com `service == nil`. Não abre os caminhos representados. As janelas ficam fora da tela, sem ativar o app; a captura é limitada ao identificador da própria janela. Não é uma captura do desktop do usuário.

A primeira tentativa com `cacheDisplay` omitia listas e controles nativos; foi descartada. As capturas finais usam a janela composta pelo sistema. O mesmo método foi aplicado a uma cópia temporária do código 1.0.6 para obter as quatro capturas anteriores. A cópia temporária não alterou o checkout nem dados do aplicativo.

A inspeção encontrou e levou a corrigir: perda dos componentes AppKit na captura inicial, botões sem leitura adequada na janela inativa, excesso de espaço entre seções vazias, indicador redundante na própria área de dispositivos, rótulo ambíguo da última sincronização e dados fictícios incompatíveis entre capacidade/progresso/estado. As capturas finais são de janelas inativas: o realce de foco do macOS pode diferir de uma janela ativa.

## Resultados reais de testes

| Execução | Declarados | Aprovados | Pulados | Testes com falha |
|---|---:|---:|---:|---:|
| Referência 1.0.6, `scripts/test.sh` sem imagens | 128 | 104 | 24 | 0 |
| Primeira 1.1.0, `scripts/test.sh --disk` | 133 | 128 | 4 | 1 |
| Reteste isolado da ejeção | 1 | 1 | 0 | 0 |
| Segunda suíte completa 1.1.0, `scripts/test.sh --disk` | 133 | 129 | 4 | 0 |

Linha final: `Test run with 133 tests in 19 suites passed after 110.958 seconds.` As contagens vêm das linhas `✔ Test` (sem o resumo) e `➜ Test`, não do total declarado. Os quatro opcionais são resistência e benchmarks. Os 24 pulos da referência incluem os testes de imagens que não foram habilitados naquela execução.

A primeira execução completa teve três expectativas falhas **no mesmo teste** de ejeção: o snapshot reportou desconexão em vez de ejeção. O reteste isolado passou em 24,605 s; a suíte completa seguinte passou, inclusive esse teste. A intermitência permanece registrada e sua causa não foi isolada. Não se apagou a execução falha nem se alterou o teste para fazê-lo passar.

Os cinco testes novos cobrem comandos conforme conexão/pausa/autorização, distinção dos rótulos de dispositivo, limites de componente dos caminhos, proporções de armazenamento extremas e títulos dos estados incompletos com data de sucesso anterior. Não são testes de clique ponta a ponta.

Os registros dessas execuções (referência, primeira execução, ejeção isolada e execução final) ficam fora do repositório, com as capturas.

## Desempenho

Não foi repetido o benchmark completo de cópia: o motor não mudou. Não se atribuem a esta versão os números antigos de desempenho como se tivessem sido medidos novamente.

Sonda isolada de renderização de quatro áreas (Visão geral, Pastas, Atividade, Ajustes), build DEBUG, snapshots fictícios, sem serviço, mesmo método de captura e dimensões:

| Medida | 1.0.6 | 1.1.0 |
|---|---:|---:|
| Tempo de parede | 5,19 s | 3,78 s |
| CPU de usuário + sistema | 3,22 s | 1,25 s |
| RSS máximo | 163 MiB | 146 MiB |
| Pico de memory footprint informado pelo sistema | 108 MiB | 90 MiB |
| Tamanho de Mirror.app em disco | 4.088 KiB | 4.520 KiB |

**Uma execução por versão**, com conteúdo de interface diferente e outras tarefas de compilação no ambiente; não é um benchmark controlado nem permite afirmar melhora percentual. Não mede CPU/RSS contínuos com janela ativa ou em segundo plano. O aumento de cerca de 432 KiB é do pacote compilado, não uma medição de RAM.

## Compilação, privacidade e pacote

Release arm64 1.1.0 gerado por `scripts/build-app.sh`, sem instalação. Assinatura ad-hoc validada com `codesign --verify --strict`. `make-dmg.sh` verificou conteúdo permitido do bundle, dependências exclusivamente do sistema, versão, assinatura, SHA-256 do executável e CDHash iguais no bundle e dentro do DMG. A imagem final foi montada somente para verificação e desmontada pelo próprio script.

Conferência de strings do release: nenhum `/Users/`, `--render-screens`, `MIRROR_TRACE` ou prefixo de preferências do renderizador. O binário passou por `strip -S` antes de assinar. Os recursos de depuração e os dados fictícios não entram no release. A inspeção de `hdiutil info` ao fim das suítes não encontrou imagens dos testes ainda montadas.

O build de produção não apresentou avisos. Em DEBUG, a API `CGWindowListCreateImage` gera aviso de depreciação, emitido em mais de uma etapa do compilador; está restrita à ferramenta de capturas. Não foram pedidas ou alteradas permissões do sistema para capturar outras aplicações.

Entregáveis locais: `build/Mirror.app`, `dist/Mirror-1.1.0.dmg` e `dist/Mirror-1.1.0.dmg.sha256`. O hash do arquivo `.sha256` acompanha o DMG. Nenhum aplicativo foi aberto usando a configuração real do usuário.

## Limitações que permanecem

- **Sem homologação em hardware físico.** Remoção física, repouso real, desligamento, login, TCC e comportamento com SSD USB real não foram exercitados.
- Não houve automação ponta a ponta dos cliques, seletores de arquivo, Finder ou exportação através da janela do app empacotado. O núcleo desses fluxos tem regressões automatizadas; capturas não provam que cada interação funciona.
- Não foi feita uma sessão manual com VoiceOver, aumento de fonte ou contraste do sistema. Há rótulos e símbolos sem dependência exclusiva de cor, mas isso não equivale a homologação de acessibilidade.
- Nenhuma medição prolongada de CPU/RAM/disco do app em segundo plano nesta entrega. A preservação das otimizações é verificada por inspeção e ausência de alterações no núcleo, não por um novo ensaio de longa duração.
- Achados técnicos residuais do [AUDIT-6](AUDIT-6.md) não foram “corrigidos” visualmente: persistência de configuração, durabilidade do marcador, estimador e amostragem de issues merecem trabalhos próprios, com testes de reprodução.
- O relatório é uma revisão técnica e de experiência, não uma prova formal de ausência de bugs ou substituto dos roteiros físicos de homologação.


## Identificação do artefato final

Versão 1.1.0, build 202612102110. SHA-256 do DMG:

`a3fee85a4d6a77a8e2ff4f595958a5f3af6a2ee264b48f655f6c2e58b85e27f5`
