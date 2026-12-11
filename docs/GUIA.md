# Guia do Mirror — instalação e uso

Para quem vai instalar e usar o Mirror. Não é preciso Terminal nem saber programar.
Os testes físicos de homologação estão em [development/HOMOLOGACAO.md](development/HOMOLOGACAO.md).

O Mirror mantém uma cópia fiel de pastas do Mac em um dispositivo externo (SSD, HD, pen-drive). O Mac
é sempre a fonte: o que muda no Mac é copiado para o dispositivo, nunca o contrário.

---

## 1. Instalar

1. Dê dois cliques em **Mirror-1.3.4.dmg** para abrir a janela de instalação no Finder.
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

- **Nova pasta no dispositivo (recomendado)** permite informar o nome da pasta exclusiva no dispositivo.
- **Raiz do dispositivo, sem criar pasta** coloca o conteúdo da origem no primeiro nível do dispositivo. O Mirror gerencia os itens que ele criou e preserva itens preexistentes. Se houver um nome em conflito, a cópia daquele item fica pendente. Esse modo aceita uma única associação por dispositivo.
- **Escolher pasta existente…** usa uma pasta que já está no dispositivo. **Outros locais** mantém a pasta Mirror e a pasta com o nome da origem na raiz.

Confirme **Iniciar espelhamento** para autorizar a associação.

O caminho final de cada cópia, o tamanho estimado e o espaço livre aparecem antes de qualquer cópia.

- Se a pasta escolhida já tiver arquivos seus, o Mirror não a usa e sugere uma subpasta exclusiva.
- Se você confirmar que quer usá-la mesmo assim, nenhum arquivo dela é apagado sem a sua confirmação.
- Pastas que se sobrepõem à de outra cópia são recusadas.

Depois de confirmar o destino da associação, a primeira cópia começa sozinha; o tempo depende do volume de dados. Depois disso, só as alterações são
copiadas, em poucos segundos.

Em **Pastas**, cada associação mostra a origem no Mac e o destino no dispositivo. Abra **Detalhes › Caminhos completos** para consultar ou copiar os caminhos. Os botões permitem pausar, retomar ou autorizar; o menu **⋯** mantém as demais ações.

**Mudar o destino depois:** menu da pasta (**⋯**) › **Alterar destino…**.

- A tela mostra o caminho atual e o novo, e o espaço necessário.
- A cópia antiga **fica onde está**; o Mirror só deixa de atualizá-la. Apague-a pelo Finder se não
  precisar mais dela.
- Em SSD formatado em APFS, a cópia atual pode ser reaproveitada sem copiar tudo de novo.

**Pasta padrão:** em **Dispositivos › Destino para novas pastas**, escolha onde as novas cópias são criadas.

**Remover a seleção:** na aba **Dispositivos**, clique em **Remover seleção…** no menu **⋯** do disco atual. Você pode ficar sem destino. As origens configuradas e as cópias existentes são mantidas.

**Trocar de dispositivo:** conectar um SSD, HD ou pen-drive não faz o Mirror usá-lo. Só o dispositivo
escolhido em **Dispositivos › Trocar dispositivo…** é usado. Mesmo depois de escolhido, nenhuma pasta é
copiada para ele automaticamente: cada uma aparece como **Aguardando autorização** até você clicar em
**Autorizar…** e escolher onde a cópia fica. Ao voltar para um dispositivo usado antes, as pastas
autorizadas nele retomam os mesmos lugares.

**Se a pasta de destino for apagada e recriada, ou trocada por outra, fora do Mirror:** o app não mexe
nela e pergunta o que fazer: usar a pasta mesmo assim (as exclusões esperam a sua confirmação) ou
escolher outro destino.

**Espaço:** a Visão geral mostra o espaço usado pelo Mirror, por outros arquivos, o espaço livre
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

## 6. Usar em segundo plano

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
| **Sincronização pausada** | Você pausou; nada é copiado até retomar |
| **Dispositivo ejetado** | Você ejetou o dispositivo. Não é um erro: a sincronização volta sozinha ao reconectar |
| **Dispositivo desconectado** | O dispositivo não está presente (cabo removido, desligado ou ausente). Também volta sozinho |
| **Sincronizado parcialmente** | Alguns itens estão temporariamente indisponíveis; há novas tentativas automáticas |
| **Atenção necessária** | Algo precisa de você; a explicação aparece logo abaixo. Exemplos: dispositivo sem espaço, exclusões em grande quantidade aguardando confirmação, disco que não responde, pasta de origem inacessível |

A **Visão geral** mostra separadamente a **última sincronização concluída** e se o dispositivo está
**conectado** agora. O Mirror só mostra **Tudo sincronizado** depois de conferir. Com o dispositivo
ausente, ele nunca afirma isso.

Na **Visão geral**, expanda **Detalhes da transferência** para ver o arquivo atual e o total já copiado. Abra **Itens pendentes** para consultar a causa e as ações disponíveis. **Dados técnicos** reúne caminho relativo, código e número de tentativas.

## 7. Ejetar o dispositivo com segurança

1. Clique em **Pausar sincronização** no Mirror. A pausa cancela a transferência em andamento e conserva a última cópia completa do arquivo.
2. Aguarde o fim da transferência e ejete pelo Finder ou Utilitário de Disco.
3. Após reconectar, clique em **Retomar sincronização**.

Se pedir a ejeção antes de pausar ou enquanto a operação ainda estiver terminando, o Mirror recusa a ejeção normal e mostra como prosseguir.

## 8. Desconectar e reconectar o SSD

Ao reconectar, o Mirror reconhece o dispositivo. Se a sincronização estiver pausada, ela aguarda **Retomar sincronização**.

**Remover o cabo sem ejetar:** evite, porque o próprio macOS avisa "Disco não ejetado corretamente" e o
sistema de arquivos do dispositivo pode ser danificado. Se acontecer, o Mirror:
- mostra **Dispositivo desconectado** e aguarda, sem insistir em acessar o disco;
- nunca trata a ausência do dispositivo como exclusão de arquivos;
- descarta a cópia interrompida ao reconectar. No dispositivo, cada arquivo fica com a versão anterior
  completa ou com a nova completa, nunca com metade.

## 9. Usar o SSD em outro computador

Você pode ejetar o SSD e usá-lo em outro Mac ou PC por quanto tempo quiser.

- **Fora da pasta Mirror** o conteúdo é seu: crie, altere e apague à vontade. O Mirror nunca mexe nisso.
- **Dentro da pasta Mirror** você pode abrir e copiar os arquivos normalmente, porque são arquivos
  comuns. **Evite alterar, criar ou apagar coisas ali.** Ao voltar ao Mac, o Mac prevalece:
  - um arquivo alterado no SSD volta à versão do Mac;
  - um arquivo criado lá dentro é removido;
  - um arquivo apagado lá é copiado de novo;
  - exclusões em grande quantidade pedem a sua confirmação antes.

  Nada do SSD é copiado de volta para o Mac.
- Se a pasta **Mirror** inteira for apagada ou renomeada no outro computador, o Mirror pede confirmação
  antes de recriá-la e não apaga nada.
- Se o SSD for **formatado**, ele passa a ser outro dispositivo. Escolha-o de novo em **Ajustes ›
  Trocar dispositivo…**; a primeira cópia é feita outra vez.

## 10. Repouso, desligamento e reinício do Mac

- **Repouso:** a cópia em andamento é interrompida com segurança. Ao acordar, o Mirror confere o
  dispositivo e retoma sozinho, sem precisar ser reaberto.
- **Desligar ou reiniciar:** o Mirror encerra sozinho, sem perguntar e sem atrasar o desligamento. A
  cópia interrompida é descartada e a versão anterior permanece. Na próxima abertura, ou no início da
  sessão se essa opção estiver ativa, ele confere tudo e continua.

## 11. Depois de uma interrupção inesperada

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

## 12. Consultar o histórico e os detalhes

- **Histórico** (o que foi copiado, atualizado, apagado, ejetado, reconectado): **Atividade**, com
  filtros por período, pasta, operação e resultado. Para exportar: **Exportar › Exportar histórico
  (CSV/TXT)…**
- **Log técnico** (detalhes internos para diagnóstico): **Atividade › Exportar › Exportar log
  técnico…** Ao relatar um problema, envie esse arquivo e o horário aproximado.

## 13. Atualizar o aplicativo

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

**Permissões após atualizar:** o macOS pode pedir de novo o acesso a Documentos, Mesa ou volumes
removíveis; basta permitir. Isso acontece porque o Mirror é assinado neste Mac, sem certificado da
Apple, e cada compilação tem uma assinatura diferente. Para evitar, veja
[development/BUILD.md](development/BUILD.md) › "Assinatura estável".

## 14. Desinstalar

1. **Ajustes** › desative **Abrir o Mirror ao iniciar a sessão**, se estiver ativo.
2. Ícone › **Encerrar o Mirror**.
3. Arraste **Aplicativos › Mirror** para o Lixo.
4. Opcional, para apagar configuração e histórico: no Finder, **Ir › Ir para a Pasta…** e apague
   `~/Library/Application Support/Mirror` e `~/Library/Preferences/local.mirror.Mirror.plist`.

**Os arquivos espelhados continuam no dispositivo**, na pasta `Mirror`, como arquivos e pastas comuns.
Eles abrem pelo Finder em qualquer computador, sem o aplicativo. Apague essa pasta só se quiser.

Se reinstalar o Mirror, escolher o mesmo dispositivo e adicionar de novo as mesmas pastas, ele oferece
**Reutilizar cópia**, sem copiar tudo outra vez.


## Interface da versão 1.2.0

- **Visão geral:** o título vem do estado real do serviço. Logo abaixo, “Última sincronização” indica a passada mais recente de uma pasta (não garante que todas estejam atualizadas) e quantas alterações estão na fila. Itens que precisam de atenção aparecem logo depois do estado, antes do progresso, do dispositivo e das pastas. O percentual é do arquivo atual. Valores com ≈ são estimados; a explicação aparece ao parar o ponteiro sobre a barra de espaço.
- **Dispositivos:** separa conexão, seleção e autorização por pasta; um dispositivo apenas conectado não recebe cópias. A pasta padrão e o identificador ficam nesta área.
- **Pastas:** uma linha por pasta com destino, quantidade de arquivos e tamanho. **Detalhes** mostra os caminhos completos, os itens ignorados e os arquivos da origem. A autorização fica acessível na própria linha.
- **Atividade:** registros por dia, busca e filtros. Selecione um registro e use **Ver detalhes…** (ou dê dois cliques) para consultar caminhos e informações técnicas. A exportação continua no menu da barra de ferramentas.
- **Ajustes:** preferências gerais, integridade, proteção de exclusões e retenção do histórico.

A barra de armazenamento usa estimativas já fornecidas pelas sincronizações. Ao desconectar o dispositivo, ela deixa de exibir valores como se fossem atuais. Nenhuma varredura extra é feita para alimentar a interface.

Na aba **Pastas**, abra **Detalhes › Ver arquivos da origem** para conferir os nomes e caminhos relativos no Mac. Use **Atualizar lista** após mudanças ou **Abrir origem no Finder** para ver todo o conteúdo. A prévia considera os itens ignorados e é limitada a até 250 entradas. O indicador de sincronização fica acima da lista.
