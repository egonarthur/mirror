# Mirror 1.1.1 — origem primeiro e novo ícone

## Correção do início

Antes, a primeira abertura priorizava escolher o dispositivo; a aba Pastas desabilitava adicionar origens quando não havia dispositivo escolhido. Em uma configuração sem pastas, mensagens de conexão podiam dominar a leitura e sugerir que o usuário precisava corrigir uma falha.

Agora a primeira ação é **Adicionar pasta de origem…**. O início orienta escolher a pasta do Mac e, depois, definir o destino. A adição funciona antes da seleção do dispositivo, usando o caminho de configuração já existente no serviço. A escolha é persistida; ao terminar, a Visão geral pede **Escolher dispositivo de destino…**. Cada associação ainda precisa de autorização explícita no dispositivo escolhido.

O rodapé usa “Espelhamento local”, evitando confundir a característica offline do produto com um estado de desconexão. O menu inicial também não diz que há espelhamento ativo antes de configurar.

A orientação é derivada do snapshot, sem mudar o estado do motor:

| Situação | Apresentação |
|---|---|
| Nenhuma origem, sem erro ou trabalho em curso | Adicione uma pasta de origem |
| Origem adicionada, nenhum dispositivo escolhido | Escolha o destino do espelho |
| Espelho configurado, dispositivo desconectado/ejetado | Estado real de desconexão/ejeção |
| Problema operacional, identidade incerta ou trabalho em andamento | Estado real do serviço, sem substituir por instrução inicial |

Sidebar, barra de menus e a lista de origens sem destino seguem a mesma lógica. A aba Pastas permite adicionar a primeira origem. A origem ainda não copiada não mostra quantidade de arquivos como se já existisse um espelho.

Quando um dispositivo já está configurado mas está ausente, a seleção da origem abre o planejamento do destino, em vez de tentar cadastrar silenciosamente em outra pasta. O formulário desabilita o seletor do dispositivo ausente e replaneja ao reconectar; consentimentos continuam sendo exigidos.

Nenhuma mudança em `sources/mirror-core`, no formato da configuração, nas guardas de escrita, no agendador ou na política de autorização. Não foram adicionados timers, sondagens de disco ou dependências.

## Ícone do aplicativo

O antigo disco e sua reflexão foram substituídos por duas superfícies sobrepostas: origem e cópia. O desenho usa base azul profunda, contorno branco na superfície da frente e azul claro na cópia. A simplificação melhora a leitura em tamanhos pequenos e dispensa detalhes de hardware.

O ícone continua sendo desenhado localmente em AppKit pelo script `make-icon.swift`, a partir de geometria vetorial, sem fontes, imagens externas ou geração online. Foram verificadas dimensões e transparência das dez representações do iconset, de 16 a 1024 px. O mesmo `.icns` é usado no app e como ícone do volume instalador.

- Novo ícone em 1024 px
- Comparação com o anterior, incluindo tamanhos pequenos

## Validação visual

**30 capturas isoladas**, inspecionadas em claro/escuro, com snapshots fictícios, modelo sem serviço e preferências temporárias, em claro e escuro, com conteúdo em 980 × 680 e 760 × 520 pontos. Incluem primeira abertura, origem adicionada antes do destino, aba Pastas, dispositivo pré-selecionado sem origens, dispositivo ausente sem origens e desconexão real de espelho configurado. Também há capturas do menu nos estados de configuração.

- Índice de todas as capturas
- Início compacto
- Origem adicionada: próxima etapa
- Dispositivo ausente, nenhuma origem: orientação correta
- Desconexão real continua visível
- Menu inicial escuro

As capturas foram inspecionadas; a limitação de altura do rodapé foi ajustada para deixar as instruções iniciais legíveis. Não representam teste manual em dispositivo físico ou automação ponta a ponta dos seletores nativos.

## Testes

Foram adicionados quatro testes:

1. Orientação para adicionar origem, sem confundir configuração inicial com desconexão de um espelho existente.
2. Falhas, identidade incerta e trabalhos ativos não são encobertos pela orientação inicial.
3. Adicionar origem sem dispositivo preserva a configuração após reabrir o serviço e mantém a origem intacta.
4. Escolher dispositivo depois da origem não copia nada antes de autorizar o destino; após autorizar, copia corretamente e preserva arquivos fora do espelho. Destino em imagem APFS descartável, não hardware pessoal.

Resultados: `Test run with 137 tests in 22 suites passed after 99.487 seconds.` Contagem das linhas individuais: **133 aprovados, 4 opcionais pulados, 0 testes com falha**. Os quatro testes novos também passaram isoladamente: `Test run with 4 tests in 3 suites passed after 1.496 seconds.`

A execução completa emitiu uma mensagem técnica `SQLite 10: disk I/O error` ao gravar um log de teste. Não houve expectativa falha; a causa dessa mensagem não foi isolada nesta alteração. Ela está preservada no registro, sem atribuição a um teste específico. A execução isolada dos quatro testes novos não emitiu essa mensagem.

Evidências: suíte completa e fluxo de origem isolado. Os testes anteriores foram preservados.

## Limites

Nenhum aplicativo foi instalado, nenhum dispositivo real foi ejetado e nenhuma configuração ou preferência real foi usada. Sem testes físicos ou medição prolongada de desempenho nesta alteração. O renderizador DEBUG continua emitindo o aviso já documentado de API de captura depreciada; ele não integra o release. Não houve commit, push ou publicação.


## Entrega verificada

`build/Mirror.app` — versão 1.1.1, build 202612102135, arm64, assinatura ad-hoc válida. `dist/Mirror-1.1.1.dmg` e `dist/Mirror-1.1.1.dmg.sha256`, verificados pelo script de empacotamento. O executável e o CDHash dentro do DMG correspondem ao app compilado. O `.icns` está incluído no bundle e no volume instalador. Sua representação de 1024 px foi extraída do bundle e comparada pixel a pixel com o preview, sem diferenças.

SHA-256: `7c623b30e78c03faeadca9823a7c0db8dbc8e9288a7e494727a61350f5832e15`.

Sem caminhos `/Users/`, marcadores DEBUG ou preferências do renderer nas strings do executável distribuído. Núcleo sem diferenças contra o commit-base 2aa94e4. Nenhuma imagem dos testes ficou montada.

Registro do build · Registro do pacote.

As capturas e os registros brutos ficam fora do repositório, guardados localmente pelo desenvolvedor. As telas podem ser renderizadas de novo com `.build/debug/Mirror --render-screens <diretorio>` (ver TESTING.md).
