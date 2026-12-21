# Guia do Mirror — instalação e uso

Para quem vai instalar e usar o Mirror. Não é preciso Terminal nem saber programar.
Válido para a versão 1.6.8.

O Mirror mantém uma cópia fiel de pastas do Mac em um dispositivo externo (SSD, HD, pen-drive). O Mac
é sempre a fonte: o que muda no Mac é copiado para o dispositivo, nunca o contrário.

---

## 1. Instalar

1. Dê dois cliques em **Mirror-<versão>.dmg** para abrir a janela de instalação no Finder.
2. Siga a seta e arraste o **Mirror** para **Aplicativos**.
3. Ejete a imagem de instalação: no Finder, botão ⏏ ao lado de **Mirror** na barra lateral.
   O arquivo `.dmg` pode ser guardado ou apagado.
4. Abra o Mirror como qualquer app: **Aplicativos**, **Spotlight** (⌘-espaço, "Mirror") ou
   **Launchpad**.

O Mirror não instala mais nada: nenhum agente, serviço ou processo auxiliar. É um único aplicativo.

## 2. Abrir pela primeira vez

Aparecem a janela principal e um ícone na **barra de menus** (canto superior direito da tela).

Se o macOS disser que **não pode verificar o desenvolvedor**, é porque o app não foi distribuído pela
Apple. Isso acontece, por exemplo, quando o `.dmg` foi baixado ou recebido por AirDrop. Para liberar,
uma única vez: **Ajustes do Sistema › Privacidade e Segurança**, role até a mensagem sobre o Mirror e
clique em **Abrir Mesmo Assim**.

## 3. Selecionar o dispositivo e a origem

1. Abra a **Visão geral**. Os USBs, SSDs e HDs disponíveis aparecem nessa tela.
2. Selecione o dispositivo, clique em **Continuar** e confirme **Usar este dispositivo**. Antes de confirmar, clique novamente no dispositivo marcado para desmarcá-lo. Imagens de disco e volumes somente leitura ficam em **Volumes indisponíveis**.
3. Clique em **Escolher pasta…** e selecione a pasta do Mac.

## 4. Definir onde ficam as cópias

A etapa **Destino** aparece na janela principal após a escolha da origem. Use **Cancelar** para voltar.

- **Nova pasta no dispositivo (recomendado):** o Mirror cria uma pasta só para essa cópia, no primeiro
  nível do dispositivo. O nome sugerido é o da pasta do Mac (por exemplo `/Volumes/SSD/Fotos`) e pode
  ser trocado.
- **Raiz do dispositivo, sem criar pasta:** o conteúdo da pasta do Mac fica solto no primeiro nível do
  dispositivo. O Mirror só cuida dos itens que ele mesmo criou; o que já estava lá fica intacto, e um
  item com nome em conflito fica pendente. Só uma pasta por dispositivo pode usar esse modo.
- **Escolher pasta existente…:** usa uma pasta que já está no dispositivo.
- **Outros locais:** **Dentro da pasta Mirror** (`/Volumes/SSD/Mirror/Fotos`) ou **Pasta com o nome da
  origem na raiz**.

Confirme **Iniciar espelhamento** para autorizar a associação.

O caminho final de cada cópia, o tamanho estimado e o espaço livre aparecem antes de qualquer cópia.

- Se a pasta escolhida já tiver arquivos seus, o Mirror não a usa e sugere uma subpasta exclusiva.
- Se você confirmar que quer usá-la mesmo assim, nenhum arquivo dela é apagado sem a sua confirmação.
- Pastas que se sobrepõem à de outra cópia são recusadas.

Depois de confirmar o destino da associação, a primeira cópia começa sozinha; o tempo depende do volume de dados. Depois disso, só as alterações são
copiadas, em poucos segundos.

Em **Pastas**, cada associação mostra o tamanho, o número de arquivos e o destino. Clique na pasta para ver o resumo: origem, destino, última sincronização e itens ignorados. Os botões permitem sincronizar, alterar destino ou autorizar e pausar; o menu **Mais** mantém as demais ações.

**Mudar o destino depois:** abra a pasta e clique em **Alterar destino** (ou **Mais › Alterar destino…**).

- A tela mostra o caminho atual e o novo, e o espaço necessário.
- A cópia antiga **fica onde está**; o Mirror só deixa de atualizá-la. Apague-a pelo Finder se não
  precisar mais dela.
- Em SSD formatado em APFS, a cópia atual pode ser reaproveitada sem copiar tudo de novo.

**Pasta padrão:** em **Dispositivo › Configuração › Pasta padrão para novas cópias**, escolha onde as novas cópias são criadas.

**A pasta `Mirror` no dispositivo** existe sempre, mesmo que nenhuma cópia fique nela: guarda, numa
subpasta oculta `.mirror`, a identificação do dispositivo e as cópias em andamento. Não a apague enquanto
usar o Mirror.

**Remover a seleção:** na aba **Dispositivo**, abra o menu **⋯** no topo e escolha **Remover seleção…**. Você pode ficar sem destino. As origens configuradas e as cópias existentes são mantidas.

**Trocar de dispositivo:** conectar um SSD, HD ou pen-drive não faz o Mirror usá-lo. Só o dispositivo
escolhido em **Dispositivo › Trocar dispositivo** é usado. Mesmo depois de escolhido, nenhuma pasta é
copiada para ele automaticamente: cada uma aparece como **Aguardando autorização** até você clicar em
**Autorizar…** e escolher onde a cópia fica. Ao voltar para um dispositivo usado antes, as pastas
autorizadas nele retomam os mesmos lugares.

**Se a pasta de destino for apagada e recriada, ou trocada por outra, fora do Mirror:** o app não mexe
nela e pergunta o que fazer: usar a pasta mesmo assim (as exclusões esperam a sua confirmação) ou
escolher outro destino.

**Espaço:** a aba **Dispositivo** mostra o espaço usado pelo Mirror, por outros arquivos, o espaço livre
agora, o que falta copiar e o espaço livre previsto ao concluir. Os valores marcados com ≈ são
estimados a partir das sincronizações, sem varreduras extras.

## 5. Conceder permissões

O macOS pede cada permissão no momento em que ela é necessária. Responda **Permitir**:

| Pedido | Quando aparece |
|---|---|
| Acesso a Documentos, Mesa ou Transferências | ao adicionar uma pasta dentro delas |
| Acesso a volumes removíveis | na primeira gravação no dispositivo |
| Notificações | na primeira vez que algo precisar da sua atenção |
| Itens de Início | só se você ativar **Abrir o Mirror ao iniciar a sessão** (pode ser preciso aprovar em Ajustes do Sistema › Geral › Itens de Início) |

Para revê-las: **Ajustes do Sistema › Privacidade e Segurança › Arquivos e Pastas › Mirror**.

## 6. Conhecer a janela

À esquerda ficam as abas: **Visão geral**, **Pastas** e **Dispositivo** (grupo Monitoramento),
**Atividade** e **Ajustes** (grupo Sistema). No rodapé, a barra fina indica o espaço usado no dispositivo e o texto indica o espaço livre. O tema claro,
escuro ou automático fica em **Ajustes › Tema da interface**.

O estado aparece pela forma do marcador e pela cor: ● verde quando concluído, ● cinza piscando enquanto
trabalha, ○ vazado em pausa ou com o dispositivo ausente, ◆ amarelo quando algo precisa de você e
◆ vermelho para erros. A cor nunca é a única pista: o texto diz o mesmo. Com **Reduzir movimento**
ativado no Mac, os indicadores de atividade ficam estáticos.

Ao voltar a uma aba, o Mirror tenta recuperar a posição de leitura durante a sessão. Para copiar
um caminho completo, clique com o botão direito na origem ou no destino no resumo de uma pasta,
na localização em **Dispositivo › Detalhes técnicos** ou no caminho nos detalhes de **Atividade**
e escolha **Copiar caminho**. A confirmação aparece no próprio lugar por um instante.

- **Visão geral:** o estado, a ação principal (pausar, retomar, sincronizar agora) e o caminho
  **Este Mac → dispositivo**. O número grande é:
  - na **primeira cópia**, o percentual do total, com velocidade e **tempo restante**;
  - numa **sincronização de alterações**, quantos arquivos já foram copiados. O total só é conhecido no
    fim, então a barra mostra atividade em vez de um percentual, e a segunda medida é o progresso do
    **arquivo atual**;
  - com tudo em dia, **100%** e a quantidade de arquivos. Com o dispositivo ausente, **—**.

  Durante a cópia, o nome do arquivo aparece sob a barra de progresso. Nomes longos são
  abreviados no meio para preservar a extensão. Passe o ponteiro sobre o nome para vê-lo inteiro.

  O ícone de sincronização gira ao receber um pedido. O sinal de conclusão ao lado da barra
  aparece somente quando todas as pastas estão sincronizadas.

  Sem cópia em andamento aparecem **Última sincronização** e **Alterações na fila**. O que precisa da
  sua decisão (exclusões em grande quantidade, pasta substituída, autorização) aparece como aviso, com o
  botão ao lado.
- **Pastas:** uma linha por pasta. Clique para ver o resumo (origem, destino, última sincronização,
  itens ignorados, pendências) e as ações; clique de novo para fechar. O menu **Mais** reúne Finder,
  **Ver arquivos da origem…** (prévia de até 250 itens), itens ignorados, atividade e remoção.
- **Dispositivo:** o dispositivo escolhido, conexão e espaço (Mirror, outros arquivos, livre). Em
  **Configuração**, a pasta padrão; em **Detalhes técnicos**, formato e identificador. **Trocar
  dispositivo** fica no topo; **Remover seleção…**, no menu **⋯**. Se o formato do dispositivo
  desperdiçar muito espaço com arquivos pequenos, aparece um aviso (veja **Formato do SSD e espaço
  ocupado**, na seção 10).
- **Atividade:** o histórico por dia, com busca e filtros. **Ver detalhes…** (ou dois cliques) mostra
  caminhos e informações técnicas. **Exportar** fica no topo.
- **Ajustes:** início com a sessão, notificações e tema; proteção contra exclusões em grande quantidade;
  conferência semanal das cópias (**Conferir agora**); frequência da revisão de todas as pastas e tempo
  de histórico; sobre.

Valores de espaço marcados com ≈ são estimados a partir das sincronizações; com o dispositivo
desconectado, eles não aparecem como se fossem atuais.

## 7. Usar em segundo plano

- **Fechar a janela não para o Mirror.** Ele continua na barra de menus e segue copiando. Para reabrir
  a janela: ícone da barra de menus › **Abrir o Mirror**.
- Para abrir o Mirror automaticamente: **Ajustes › Abrir o Mirror ao iniciar a sessão**. Ele inicia só
  com o ícone na barra de menus, sem janela.
- **Pausar:** ícone › **Pausar sincronização**, e depois **Retomar sincronização**. Para pausar só uma
  pasta, use o botão de pausa dela em **Pastas**.
- **Encerrar de verdade:** ícone › **Encerrar o Mirror** (ou ⌘Q com a janela aberta). Tudo para e
  nenhum processo continua rodando. Nada reabre o Mirror sozinho, a não ser o início da sessão, se
  você ativou essa opção.

### O que cada estado significa

| Estado | Significado |
|---|---|
| **Tudo sincronizado** | Tudo foi conferido e o dispositivo está igual às pastas |
| **Sincronizando** / **Realizando primeira cópia** | Copiando agora |
| **Preparando sincronização** | Conferindo as pastas, por exemplo ao abrir o app, ao reconectar o dispositivo ou ao acordar o Mac |
| **Aguardando arquivo** | Um arquivo ainda está sendo salvo por outro app; ele é copiado assim que terminar |
| **Pasta em alteração contínua** | Uma pasta está recebendo muitas alterações seguidas há vários minutos (por exemplo, um build, um app gerando ou regravando muitos arquivos). Enquanto ela muda, o Mirror não a sincroniza. A cada 30 minutos ele confere a pasta: se ela estiver parada há pelo menos 5 minutos, sincroniza; se ainda estiver mudando, não faz nada e confere de novo 30 minutos depois. A Visão geral mostra um aviso com o horário da próxima verificação. Nada é perdido; **Sincronizar** copia na hora |
| **Sincronização pausada** | Você pausou; nada é copiado até retomar |
| **Dispositivo ejetado** | Você ejetou o dispositivo. Não é um erro: a sincronização volta sozinha ao reconectar |
| **Dispositivo desconectado** | O dispositivo não está presente (cabo removido, desligado ou ausente). Também volta sozinho |
| **Sincronizado parcialmente** | Alguns itens estão temporariamente indisponíveis; há novas tentativas automáticas |
| **Atenção necessária** | Algo precisa de você; a explicação aparece logo abaixo. Exemplos: dispositivo sem espaço, exclusões em grande quantidade aguardando confirmação, disco que não responde, pasta de origem inacessível |

A **Visão geral** mostra separadamente a **última sincronização concluída** e se o dispositivo está
**conectado** agora. O Mirror só mostra **Tudo sincronizado** depois de conferir. Com o dispositivo
ausente, ele nunca afirma isso.

Na **Visão geral**, o painel central mostra o caminho Mac → dispositivo, o progresso, a velocidade e o tempo restante (veja "Conhecer a janela", acima). Itens pendentes aparecem num aviso com **Ver pasta**; nos detalhes da pasta, **itens pendentes** mostra a causa e as ações disponíveis, e o ícone ⓘ de cada item reúne caminho relativo, código e número de tentativas.

## 8. Ejetar o dispositivo com segurança

1. Clique em **Pausar sincronização** no Mirror. A pausa cancela a transferência em andamento e conserva a última cópia completa do arquivo.
2. Aguarde o fim da transferência e ejete pelo Finder ou Utilitário de Disco.
3. Após reconectar, clique em **Retomar sincronização**.

Se pedir a ejeção antes de pausar ou enquanto a operação ainda estiver terminando, o Mirror recusa a ejeção normal e mostra como prosseguir.

## 9. Desconectar e reconectar o SSD

Ao reconectar, o Mirror reconhece o dispositivo. Se a sincronização estiver pausada, ela aguarda **Retomar sincronização**.

**Remover o cabo sem ejetar:** evite, porque o próprio macOS avisa "Disco não ejetado corretamente" e o
sistema de arquivos do dispositivo pode ser danificado. Se acontecer, o Mirror:
- mostra **Dispositivo desconectado** e aguarda, sem insistir em acessar o disco;
- nunca trata a ausência do dispositivo como exclusão de arquivos;
- descarta a cópia interrompida ao reconectar. No dispositivo, cada arquivo fica com a versão anterior
  completa ou com a nova completa, nunca com metade.

## 10. Usar o SSD em outro computador

Você pode ejetar o SSD e usá-lo em outro Mac ou PC por quanto tempo quiser.

- **Fora das pastas de cópia** o conteúdo é seu: crie, altere e apague à vontade. O Mirror nunca mexe
  nisso.
- **Dentro das pastas de cópia** você pode abrir e copiar os arquivos normalmente, porque são arquivos
  comuns. **Evite alterar, criar ou apagar coisas ali.** Ao voltar ao Mac, o Mac prevalece:
  - um arquivo alterado no SSD volta à versão do Mac;
  - um arquivo criado lá dentro é removido;
  - um arquivo apagado lá é copiado de novo;
  - exclusões em grande quantidade pedem a sua confirmação antes.

  Nada do SSD é copiado de volta para o Mac.
- Se a pasta **Mirror** inteira for apagada ou renomeada no outro computador, o Mirror pede confirmação
  antes de recriá-la e não apaga nada.
- Se o SSD for **formatado**, ele passa a ser outro dispositivo. Escolha-o de novo em **Dispositivo ›
  Trocar dispositivo**; a primeira cópia é feita outra vez.

### Formato do SSD e espaço ocupado

Em exFAT e FAT, cada arquivo ocupa no mínimo um bloco inteiro do dispositivo, por menor que seja. Num SSD
grande em exFAT, o bloco costuma ser de 128 KB: um arquivo de 2 KB ocupa 128 KB. Com muitos arquivos
pequenos (código, fotos em miniatura, documentos), a cópia pode ocupar duas ou três vezes o tamanho que tem
no Mac. Em APFS, o bloco é de 4 KB e quase não há desperdício.

Quando isso acontece, a tela **Dispositivo** mostra o aviso **O formato do dispositivo desperdiça espaço**,
com o tamanho dos arquivos, o espaço que ocupam e uma estimativa em APFS. **Como resolver…** mostra o passo
a passo e abre o **Utilitário de Disco**. O Mirror nunca formata o dispositivo: reformatar apaga tudo nele,
inclusive o que não é cópia do Mirror, e essa decisão é sua. Ao escolher um dispositivo com blocos grandes,
a confirmação também avisa disso, antes da primeira cópia.

Para reformatar:
1. Guarde em outro lugar o que houver no SSD além das cópias do Mirror.
2. Pause a sincronização. Sem a pausa, o Mirror não libera o SSD e o Utilitário de Disco não consegue
   apagá-lo.
3. No **Utilitário de Disco**, selecione o SSD, clique em **Apagar** e escolha **APFS**. Escolha exFAT
   só se também for usar o SSD no Windows.
4. Retome a sincronização, escolha o SSD de novo em **Dispositivo › Trocar dispositivo** e autorize as
   pastas. A primeira cópia é refeita a partir do Mac.

## 11. Repouso, desligamento e reinício do Mac

- **Repouso:** a cópia em andamento é interrompida com segurança. Ao acordar, o Mirror confere o
  dispositivo e retoma sozinho, sem precisar ser reaberto.
- **Desligar ou reiniciar:** o Mirror encerra sozinho, sem perguntar e sem atrasar o desligamento. A
  cópia interrompida é descartada e a versão anterior permanece. Na próxima abertura, ou no início da
  sessão se essa opção estiver ativa, ele confere tudo e continua.

## 12. Depois de uma interrupção inesperada

Queda de energia, Mac travado ou Mirror forçado a encerrar não dão aviso. Por isso o Mirror não depende
de nenhum aviso:
- cada cópia é gravada primeiro em um arquivo temporário e confirmada no disco. Só então ela substitui a
  versão anterior, numa única operação;
- na próxima abertura, o Mirror não presume nada. Ele confere todas as pastas contra o dispositivo,
  apaga temporários de cópias interrompidas e só então mostra **Tudo sincronizado**.

**Limite real:** uma queda de energia ou a remoção do cabo no meio de uma gravação pode danificar o
próprio sistema de arquivos do dispositivo, principalmente em exFAT ou FAT. Nenhum aplicativo consegue
impedir isso por completo. Se o macOS disser que o disco precisa de reparo, use **Utilitário de Disco ›
Primeiros Socorros**. Depois, o Mirror recopia o que estiver diferente.

## 13. Consultar o histórico e os detalhes

- **Histórico** (o que foi copiado, atualizado, apagado, ejetado, reconectado): **Atividade**, com
  filtros por período, pasta, operação e resultado. Para exportar: **Exportar › Exportar histórico
  (CSV/TXT)…**
- **Log técnico** (detalhes internos para diagnóstico): **Atividade › Exportar › Exportar log
  técnico…** Ao relatar um problema, envie esse arquivo e o horário aproximado.

## 14. Atualizar o aplicativo

1. Ícone da barra de menus › **Encerrar o Mirror**.
2. Abra o novo `.dmg` e arraste o **Mirror** para **Aplicativos** › **Substituir**.
3. Ejete a imagem e abra o Mirror.

Tudo continua como estava: pastas configuradas, dispositivo autorizado, preferências, histórico e
arquivos espelhados. Esses dados ficam fora do aplicativo:
- `~/Library/Application Support/Mirror` (configuração, histórico e estado);
- `~/Library/Preferences/local.mirror.Mirror.plist` (preferências);
- a pasta `Mirror` no dispositivo, com a identidade dele em `Mirror/.mirror/volume.json`.

Na primeira abertura após a atualização, o Mirror só confere: compara as pastas com o dispositivo e
copia apenas as diferenças, sem refazer a primeira cópia.

**Permissões após atualizar:** se o Mirror foi compilado com o certificado local "Mirror - assinatura
local", o macOS mantém o acesso a Documentos, Mesa e volumes removíveis entre versões; só a primeira
versão assinada com ele pede de novo. Sem esse certificado, o macOS pode pedir o acesso após cada
atualização; basta permitir. Veja [development/BUILD.md](development/BUILD.md) › "Assinatura estável".

## 15. Desinstalar

1. **Ajustes** › desative **Abrir o Mirror ao iniciar a sessão**, se estiver ativo.
2. Ícone › **Encerrar o Mirror**.
3. Arraste **Aplicativos › Mirror** para o Lixo.
4. Opcional, para apagar configuração e histórico: no Finder, **Ir › Ir para a Pasta…** e apague
   `~/Library/Application Support/Mirror` e `~/Library/Preferences/local.mirror.Mirror.plist`.

**Os arquivos espelhados continuam no dispositivo**, nas pastas onde ficam as cópias, como arquivos e
pastas comuns. Eles abrem pelo Finder em qualquer computador, sem o aplicativo. Apague-os só se quiser.
A pasta `Mirror` (com a subpasta oculta `.mirror`) também pode ser apagada depois de desinstalar.

Se reinstalar o Mirror, escolher o mesmo dispositivo e adicionar de novo as mesmas pastas, ele oferece
**Reutilizar cópia**, sem copiar tudo outra vez.
