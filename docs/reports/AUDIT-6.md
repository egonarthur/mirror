# Auditoria independente e reformulação — Mirror 1.1.0

Data: 10 de dezembro de 2026. Base: commit 82cf82c (1.0.6). Nenhum commit ou push solicitado.

## Diagnóstico anterior à implementação

### Técnica

| Achado | Evidência | Impacto e decisão |
|---|---|---|
| Adição de pastas em dois caminhos | `addFolder` (fluxo legado/offline) e `addRequests` (planejamento de destinos) repetem validação, persistência e registros | Risco de divergência de regras. Unificação exige preservar consentimentos e adição com dispositivo ausente; não remover na reformulação visual. |
| Serviço muito concentrado | `MirrorService.swift`, 2.153 linhas: ciclo de vida, configuração, agendamento, destino, estimativas e snapshots | Custo de manutenção alto. Dividir exige revisão de confinamento às filas. **Não reestruturar nesta entrega.** |
| Persistência sem confirmação ao comando | `removeFolder`, `setFolderPaused`, `setExclusions`, `confirmSourceReplacement`: `try? saveConfig()` após mutação | Falha de disco pode deixar uma alteração válida só nesta sessão; há registro no histórico, mas o chamador não recebe o erro. Correção futura deve definir rollback e cancelamento; não mudar o motor durante o redesign. |
| Último sucesso não significa todas as pastas concluídas | `buildSnapshot` usa máximo de `stats.lastSuccess`; `finishSync` registra passada concluída mesmo com itens pendentes | Rotular como última passada e explicar o escopo; o estado geral continua sendo o do motor. Não inferir sucesso pela data. |
| Quantidade pendente não é fila completa de arquivos | snapshot soma escopos sujos e pendências não críticas; não conta cada arquivo ainda não descoberto | Manter rótulo de operações reportadas; não apresentar total de transferência ou percentual geral inventado. |
| Contagem visível de problemas é limitada | snapshot limita issues a 1.000; `activeIssues` filtra essa amostra | Usar contagens por associação quando disponíveis; detalhes continuam limitados. Não prometer listagem ilimitada. |
| Histórico sujeito a resposta antiga | `ActivityView.reload` aplica resultado detached sem verificar filtro vigente | Corrigir no frontend com identificação de requisição e filtro; impedir consultas de atualização sobrepostas. |
| Estimativa de origem pode parecer completa apesar de falha de leitura | `estimate` continua em erros do enumerador e ignora resourceValues indisponíveis | Estimativa não é garantia de capacidade; preservar indicação aproximada. Correção do estimador fica registrada, sem alteração do núcleo. |
| Build pode usar executável antigo se compilação falhar | `build-app.sh`: pipeline termina em `|| true`, depois apenas verifica existência do binário | Remover mascaramento de erro antes de gerar 1.1.0. |
| Distância entre regra e implementação de E/S na UI | `Finder.reveal` chama `fileExists` síncrono; exportação já usa fila separada | Retirar sondagem de disco no clique do Finder; nenhum novo scan para indicadores. |
| Marcador tem durabilidade distinta das cópias | `writeMarker` ignora retorno de `F_FULLFSYNC`; cópias exigem confirmação | Risco residual sob perda de energia: identidade/configuração podem precisar recuperação. Não substituir protocolo de marcador sem revisão própria. |

O motor tem defesas concretas: guarda por associação, token/UUID, detecção de substituição, retenção de exclusões, escrita temporária, estabilidade da origem, retry e reconciliação. Isso não equivale a prova formal contra todas as corridas do sistema de arquivos. Os testes de imagens não homologam hardware USB físico.

### Interface e usabilidade

- Sidebar nativa já existe e é adequada; falta uma área explícita para dispositivos.
- Visão geral distribui estado, armazenamento e métricas em cards equivalentes; falta uma leitura rápida das associações.
- Dispositivo conectado, escolhido e autorizado não têm distinção suficientemente explícita.
- Associação mostra caminhos absolutos truncados, sem relação visual clara Mac → dispositivo.
- Histórico reserva 300 pt para um inspetor vazio; filtros em uma linha excedem janelas pequenas.
- Setup afirma que tudo fica em Mirror, contradizendo os destinos personalizados.
- Estado tem pulso contínuo e transição animada sem necessidade operacional.
- Armazenamento pode exceder a largura: valores provêm de instantes diferentes. Limitar a representação visual, preservando os valores e o aviso de estimativa.
- Primeira abertura lança modal automaticamente; a janela deveria explicar a próxima ação e permitir escolher o momento de começar.
- Detalhes importantes (autorizar associação) ficam escondidos em menus de pasta.

## Direção visual definida a partir do pedido

SwiftUI/AppKit, tipografia do sistema, cores semânticas, sidebar em material nativo. Cinco áreas: Visão geral, Dispositivos, Pastas, Atividade e Ajustes. Visão geral: estado dominante, progresso do arquivo explicitamente identificado, resumo compacto, armazenamento e associações em linhas. Pastas: origem/destino legíveis e caminhos completos expansíveis. Dispositivos: seleção explícita, conexão separada de autorização e lista dos demais volumes sem leitura de marcadores pela UI. Histórico: lista cronológica e detalhes sob demanda. Ajustes ficam voltados às preferências e proteção.

Sem dependências, timers ou varreduras novos. Preservar os limites de atualização com janela oculta. Não alterar formato de configuração, agendamento, scanner, planner, guardas, cópia, exclusões ou autorização.

## Validação e entrega

Resultados e limitações reais serão registrados em `INTERFACE-1.1.0.md` após execução. Capturas usam snapshots fictícios, modelo sem serviço e preferências temporárias. Elas verificam apresentação, não provam funcionamento dos fluxos nem homologação física.


## Achado durante a validação

A primeira suíte completa com imagens teve uma falha intermitente no teste existente `ejectDuringLargeReplace`: desmontagem liberada e cópia preservada, mas o snapshot apareceu como desconexão em vez de ejeção. Foram três expectativas falhas em um teste. O reteste isolado passou; a segunda suíte completa passou. A causa da intermitência não foi isolada. Não se atribui a falha à carga concorrente sem evidência adicional, nem se afirma que a repetição a corrigiu. Núcleo e testes anteriores não foram modificados.

A limitação de 1.000 issues merece investigação específica: `buildSnapshot` usa a amostra para decidir o status de cada pasta, apesar de obter contagens completas em `issueCounts`. Uma pasta cujos problemas ficaram fora da amostra pode ser representada sem eles. Esta auditoria identifica o caminho no código; não foi acrescentado um teste de reprodução dessa condição nesta entrega. Isso fica como risco residual do motor, sem alegação de correção pelo frontend.
