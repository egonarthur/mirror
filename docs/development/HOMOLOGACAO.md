# Roteiro de homologação física (M1–M19)

Testes que só podem ser feitos com hardware real e uso prolongado. **Nenhum deles foi executado pelo
desenvolvimento** — os resultados abaixo devem ser preenchidos por quem executar.

Tempo estimado: ~3 h para M1–M8 e M10–M19; M9 dura 7 dias com uso normal. Os testes automáticos
estão em [TESTING.md](TESTING.md); este roteiro cobre o que só o hardware e o uso real mostram.

---

## Antes de começar (uma única vez)

1. **Dispositivo de teste.** Use um pen-drive, SSD ou HD **sem dados importantes**. O Mirror só grava
   nas pastas que você autorizar e na pasta `Mirror` que ele cria, mas alguns testes arrancam o cabo, o que pode danificar o
   sistema de arquivos do dispositivo. **Não use seu disco pessoal nem qualquer disco com dados seus.**
   Neste roteiro ele é chamado de `TESTE` — troque pelo nome real.
2. **Instale o app você mesmo** (nada é instalado automaticamente): abra o DMG da versão em teste
   (`dist/Mirror-<versão>.dmg`) e arraste o Mirror para Aplicativos. Anote a versão no registro. Passo a passo e
   permissões: [../GUIA.md](../GUIA.md).
3. **Pasta de teste** com arquivos descartáveis. Cole no Terminal (cria ~1,1 GB em `~/MirrorTeste`):
   ```
   mkdir -p ~/MirrorTeste/fotos ~/MirrorTeste/docs
   for i in $(seq 1 500); do head -c 200000 /dev/urandom > ~/MirrorTeste/fotos/foto-$i.bin; done
   for i in $(seq 1 50); do echo "documento $i" > ~/MirrorTeste/docs/doc-$i.txt; done
   head -c 1000000000 /dev/urandom > ~/MirrorTeste/grande.bin
   ```
4. No Mirror: escolha `TESTE` como dispositivo, escolha **somente** `~/MirrorTeste` como origem e
   mantenha a opção **Nova pasta no dispositivo (recomendado)** com o nome `MirrorTeste`. Confirme
   **Iniciar espelhamento** e aguarde **Tudo sincronizado**. A cópia fica em `/Volumes/TESTE/MirrorTeste`.

### A conferência usada em todos os testes

Compara byte a byte a pasta de teste com a cópia (somente leitura, não altera nada):
```
diff -rq ~/MirrorTeste "/Volumes/TESTE/MirrorTeste" && echo "IGUAL"
```
- Aprovado: a única linha impressa é `IGUAL`.
- Reprovado: aparece qualquer linha `Files … differ`, `Only in …` ou erro.
- Exceção: linhas citando apenas `.DS_Store` (o Finder cria esse arquivo quando você abre a pasta) ou,
  em dispositivos exFAT/FAT32, arquivos começando com `._` (o macOS cria para guardar atributos) não
  indicam falha.

E esta, que deve mostrar **nada** depois de **Tudo sincronizado** (temporários de cópias interrompidas):
```
ls "/Volumes/TESTE/Mirror/.mirror/tmp"
```

### Como provocar uma cópia grande quando o teste pedir "durante uma cópia"

```
head -c 3000000000 /dev/urandom > ~/MirrorTeste/novo-grande.bin
```
Espere ~5 s; o Mirror mostra **Sincronizando** e o nome `novo-grande.bin` com a barra de progresso.

### Se algo der errado

Atividade › **Exportar** › **Log técnico** — guarde o arquivo e anote o horário. Ele contém o que
aconteceu internamente e ajuda a diagnosticar.

---

## M1 — Arrancar o cabo durante uma cópia

1. Inicie uma cópia grande (ver acima).
2. Com a barra de progresso andando, **arranque o cabo** do dispositivo.
3. Aguarde 30 s. Reconecte.

**Esperado:** em poucos segundos o estado vira **<nome> desconectado** (marcador vazado, sem aviso,
sem pedir nada). O número central mostra **—**, nunca 100%. O macOS pode avisar "Disco não ejetado corretamente" — isso é normal. Após
reconectar: **Sincronizando** e depois **Tudo sincronizado**, sem você clicar em nada. Conferência: `IGUAL`;
pasta `tmp` vazia.

**Falha se:** o app pedir para ser reaberto; ficar em "Dispositivo desconectado" mais de 2 min com o
dispositivo conectado; aparecer `novo-grande.bin` com tamanho diferente no dispositivo depois de
"Tudo sincronizado"; a conferência não der `IGUAL`.

## M2 — Pausar uma cópia e ejetar

1. Inicie uma cópia grande na mídia de teste.
2. Peça a ejeção pelo Finder. O disco deve permanecer conectado e o Mirror deve pedir a pausa.
3. Pause no Mirror, aguarde a transferência parar e tente ejetar novamente. Confira o estado **Dispositivo ejetado**.
4. Reconecte e confira que a cópia anterior continua intacta e que o Mirror fica pausado. Clique em **Retomar** e confirme a nova cópia.
5. Repita usando o Utilitário de Disco.

## M3 — Repouso

1. Inicie uma cópia grande.
2. Menu Apple › **Repouso**. Espere 1 min. Acorde o Mac.
3. Variante: durante o repouso, desconecte o dispositivo; acorde; reconecte.

**Esperado:** até ~1 min depois de acordar (ou de reconectar), **Sincronizando** e depois **Tudo
sincronizado**, sem intervenção. Conferência `IGUAL`.

**Falha se:** o estado ficar parado (ex.: "Preparando sincronização" por mais de 5 min) ou só voltar a
funcionar reabrindo o app.

## M4 — Encerramento inesperado

**M4a (simples):** durante uma cópia grande, abra o Monitor de Atividade, selecione **Mirror** ›
botão **(x)** › **Forçar Encerramento**. Abra o Mirror de novo.

**M4b (opcional, mais severo):** feche os outros apps e, durante uma cópia, mantenha o botão de
liga/desliga pressionado até o Mac desligar. Ligue e abra o Mirror.

**Esperado:** ao abrir, o Mirror confere tudo e chega a **Tudo sincronizado**; conferência `IGUAL`;
pasta `tmp` vazia. No dispositivo, o arquivo que estava sendo copiado ou não existe ou está **completo**
(nunca pela metade).

**Falha se:** a conferência mostrar diferença depois de "Tudo sincronizado"; sobrar arquivo em `tmp`;
o app não abrir.

> Observação: o Mirror **não** se reabre sozinho depois de um encerramento inesperado. Isso é uma
> decisão de produto (D16), não um defeito: nada fica instalado no sistema para reabri-lo.

## M5 — Abertura ao iniciar a sessão

1. O app precisa estar em Aplicativos. Ajustes › ative **Abrir o Mirror ao iniciar a sessão**.
2. Menu Apple › **Encerrar Sessão**. Entre de novo.
3. Repita com Menu Apple › **Reiniciar**.

**Esperado:** o ícone do Mirror aparece na barra de menus, **sem** abrir janela; o estado chega a
**Tudo sincronizado**.

**Falha se:** o app não abrir, ou abrir a janela principal, ou pedir algo.

## M6 — Dispositivo cheio

Use um dispositivo pequeno **ou** uma imagem de 200 MB (não precisa de hardware):
```
hdiutil create -size 200m -fs APFS -volname TESTECHEIO ~/Desktop/testecheio.dmg && open ~/Desktop/testecheio.dmg
```
1. **Dispositivo › Trocar dispositivo** › escolha `TESTECHEIO`. Em **Pastas**, **Autorizar…** a pasta de
   teste com a opção recomendada. Ela (1,1 GB) não cabe.

**Esperado:** o Mirror copia o que couber e mostra **"O dispositivo está sem espaço disponível."**,
sem repetir em laço (CPU baixa no Monitor de Atividade). Apague arquivos de `~/MirrorTeste/fotos` até
caber: em até 5 min ele retoma sozinho e chega a **Tudo sincronizado**.

Ao terminar: **Dispositivo › Trocar dispositivo** › volte para `TESTE`; ejete e apague `testecheio.dmg`.

## M7 — Arquivos do iCloud não baixados

Requer iCloud Drive com **Otimizar Armazenamento do Mac**.
1. Crie uma pasta no iCloud Drive (ex.: `MirrorNuvem`) com alguns arquivos de teste e adicione-a ao Mirror.
   Aguarde **Tudo sincronizado**.
2. No Finder, clique com o botão direito num dos arquivos › **Remover Download**.
3. Pasta › **Sincronizar agora**.

**Esperado:** a cópia no dispositivo **continua lá**; o item aparece como pendência informativa
("não está baixado neste Mac… A cópia existente foi preservada"); o arquivo **não** é baixado de volta
(o ícone de nuvem permanece no Finder).

**Falha se:** a cópia sumir do dispositivo ou o arquivo voltar a ser baixado sozinho.

## M8 — Permissão de pastas protegidas

1. Crie `~/Documents/MirrorTeste2` com alguns arquivos de teste e adicione **só essa subpasta**.

**Esperado:** o macOS pergunta **uma vez** se o Mirror pode acessar Documentos. Permitindo: sincroniza.
Variante: se negar, o Mirror mostra "Sem permissão para ler…" e **nada é apagado** no dispositivo;
Ajustes do Sistema › Privacidade e Segurança › Arquivos e Pastas › permitir → volta a funcionar.

## M9 — Longa duração (7 dias)

Deixe o Mirror funcionando com uso normal do Mac (incluindo repouso, desconectar e reconectar o
dispositivo). No dia 1 e no dia 7, anote:
- Monitor de Atividade › Memória do **Mirror** — esperado: estável, sem crescimento contínuo
  (referência medida em repouso: ~41 MB).
- CPU do Mirror sem cópias em andamento — esperado: ~0 %.
- `du -sh ~/Library/Application\ Support/Mirror` — esperado: crescimento pequeno e limitado.
- Ajustes › **Conferir agora** — esperado: "… nenhuma divergência." (ou divergências **substituídas**).
- Conferência: `IGUAL`.

**Falha se:** memória crescendo dia a dia; CPU alta parada; o app aparentar normalidade mas a
conferência mostrar diferenças com "Tudo sincronizado".

## M10 — Outro dispositivo com o mesmo nome

Requer um segundo dispositivo de teste.
1. Renomeie o segundo dispositivo para exatamente `TESTE` e crie nele uma pasta `Mirror` com um arquivo
   qualquer.
2. Ejete o dispositivo verdadeiro. Conecte o segundo.

**Esperado:** **Dispositivo desconectado** (o segundo disco não é reconhecido como o seu); nada é criado, alterado ou apagado no segundo dispositivo
(o arquivo que você criou continua lá). Reconectando o verdadeiro: sincroniza normalmente.

## M11 — Ciclo de vida do aplicativo (1.0.2)

Faça com uma pasta de teste sendo espelhada. Após cada passo, confira no Monitor de Atividade
(busque "Mirror") quantos processos existem.

| Passo | Esperado |
|---|---|
| a. Feche a janela (botão vermelho) | Ícone continua na barra de menus; alterar um arquivo na pasta de teste é copiado em poucos segundos |
| b. Clique no ícone › Abrir o Mirror | Janela reaparece com o estado atual |
| c. Minimize (amarelo) e oculte (⌘H) | Sincronização continua; ao voltar, estado atualizado |
| d. Janela fechada por 10 min, depois altere um arquivo | Copiado em poucos segundos (App Nap não atrasa) |
| d2. Monitor de Atividade › aba CPU, com a janela **aberta e visível** enquanto você altera arquivos; depois feche a janela | Anote o % de CPU do Mirror nos dois casos (não foi possível medir a janela visível sem você); fechada deve ficar perto de 0–1% |
| e. Menu da barra › Encerrar (ou ⌘Q) | Se houver cópia em andamento, pede confirmação; depois **nenhum** processo "Mirror" no Monitor de Atividade |
| f. Monitor de Atividade › Mirror › (x) › Encerrar (normal) | Encerra **sem** pedir confirmação; nenhum processo restante |
| g. Forçar Encerramento e esperar 2 min | O Mirror **não** reaparece |
| h. Abrir o Mirror de novo pelo Finder | Reconcilia e chega a **Tudo sincronizado**; conferência `IGUAL` |
| i. Ajustes › Itens de Início (Ajustes do Sistema › Geral › Itens de Início) | Só o Mirror aparece como item de abertura (se ativado no app); **nenhum** agente ou item em segundo plano do Mirror |

**Falha se:** sobrar processo após encerrar; o app reaparecer sozinho; aparecer item de segundo plano
instalado pelo Mirror; alteração não copiada com a janela fechada.

> Disco travado no sistema (não respondendo): não há forma segura de provocar com hardware comum; o
> comportamento é coberto por teste automático com volume simulado (ver TESTING.md).

## M12 — Desligar e reiniciar o Mac com o Mirror funcionando (1.0.4)

1. Inicie uma cópia grande.
2. Menu Apple › **Reiniciar…** › Reiniciar.
3. Depois de entrar de novo, abra o Mirror, a menos que ele já abra no início da sessão.
4. Repita com Menu Apple › **Desligar…** e, depois, ligue o Mac.

**Esperado:**
- o Mirror **não** pergunta nada e **não** atrasa o desligamento;
- depois de religar, ele mostra **Preparando sincronização** e depois **Tudo sincronizado**;
- conferência `IGUAL`; pasta `tmp` vazia;
- `novo-grande.bin` no dispositivo está completo ou não existe.

**Falha se:**
- o macOS disser que o Mirror impediu o desligamento;
- sobrar algum processo Mirror;
- a conferência mostrar diferença depois de "Tudo sincronizado".

## M13 — SSD usado em outro computador (1.0.4)

Requer outro Mac ou PC. **Use o dispositivo de teste, não o seu disco pessoal.**
1. Com **Tudo sincronizado**, ejete `TESTE` pelo Finder.
2. Enquanto ele estiver fora, altere a origem no Mac: edite `~/MirrorTeste/docs/doc-1.txt` e apague
   `~/MirrorTeste/docs/doc-2.txt`.
3. No outro computador:
   - crie na **raiz** do dispositivo um arquivo `pessoal.txt` (fora da pasta de cópia);
   - abra e copie alguns arquivos de `MirrorTeste` para o outro computador;
   - edite `MirrorTeste/docs/doc-3.txt`;
   - crie `MirrorTeste/docs/extra.txt`.
4. Ejete no outro computador e reconecte ao Mac. Aguarde.

**Esperado:**
- o Mirror reconhece o dispositivo sozinho e chega a **Tudo sincronizado**;
- conferência `IGUAL`: `doc-1` atualizado, `doc-2` removido, `doc-3` com o conteúdo do Mac e
  `extra.txt` removido;
- `pessoal.txt` continua na raiz do dispositivo, intocado;
- nada mudou no Mac por causa das alterações feitas no outro computador.

**Variante:** no outro computador, renomeie a pasta `Mirror` (a área de controle) para `Mirror-antigo` e
reconecte.
- Esperado: o Mirror **pede confirmação** antes de recriar a pasta e não apaga nem altera `Mirror-antigo`
  nem `MirrorTeste`.

**Falha se:**
- algo fora da pasta de cópia e da pasta `Mirror` for alterado;
- alguma mudança voltar para o Mac;
- a pasta for recriada sem confirmação.

## M14 — Instalação e atualização pelo DMG (1.0.4)

1. Com o Mirror já configurado e em **Tudo sincronizado**, anote:
   - em **Visão geral**, a última sincronização;
   - em **Atividade**, as últimas linhas.
2. Ícone › **Encerrar o Mirror**.
3. Abra o DMG, arraste o Mirror para **Aplicativos** › **Substituir**. Ejete o DMG. Abra o Mirror pelo
   Spotlight.
4. Confirme em **Ajustes** (ou Sobre) que a versão é a do DMG.

**Esperado:**
- mesmas pastas, mesmo dispositivo e mesmas preferências;
- histórico anterior ainda em **Atividade**;
- **Preparando sincronização** seguido de **Tudo sincronizado**, sem refazer a primeira cópia (termina
  em segundos ou minutos, não no tempo da primeira cópia);
- conferência `IGUAL`.

Registre se o macOS pediu de novo as permissões de pastas. Com o certificado local, isso só pode
acontecer na primeira versão assinada com ele; com assinatura *ad hoc*, pode acontecer em toda versão.

**Falha se:**
- alguma pasta, preferência ou o dispositivo for esquecido;
- o histórico sumir;
- a primeira cópia recomeçar do zero;
- o DMG mostrar algo além de Mirror e Aplicativos;
- o app não abrir.

## M15 — Locais da cópia (1.0.5, 1.2.0)

**Use o dispositivo de teste, não o seu disco pessoal.** Confira cada caminho exibido em **Resultado**
antes de confirmar.
1. Antes, crie no dispositivo pelo Finder: `Pessoal/foto.txt`, `leia-me.txt` e a pasta vazia `Backup`.
2. Crie no Mac `~/MirrorTeste2`, `~/MirrorTeste3` e `~/MirrorTeste4`, com alguns arquivos.
3. **Pastas › Adicionar pasta** › `~/MirrorTeste2` › **Outros locais › Dentro da pasta Mirror** ›
   **Iniciar espelhamento**.
4. **Adicionar pasta** › `~/MirrorTeste3` › **Escolher pasta existente…** › `Backup` › **Iniciar
   espelhamento**.
5. **Adicionar pasta** › `~/MirrorTeste4` › **Raiz do dispositivo, sem criar pasta**.
6. **Raiz direta** (requer `TESTE2`, sem nenhuma pasta autorizada nele): crie em `TESTE2` um arquivo seu
   `leia-me.txt` e, no Mac, `~/MirrorTeste4/leia-me.txt` com outro conteúdo. **Dispositivo › Trocar
   dispositivo** › `TESTE2` › em **Pastas**, **Autorizar…** `MirrorTeste4` com **Raiz do dispositivo, sem
   criar pasta**. Ao terminar, volte para `TESTE`.

**Esperado:**
- cópias em `/Volumes/TESTE/Mirror/MirrorTeste2` e `/Volumes/TESTE/Backup/MirrorTeste3`;
- no passo 5, a recusa "O espelhamento diretamente na raiz aceita uma origem por dispositivo…";
- no passo 6, os arquivos de `MirrorTeste4` ficam soltos na raiz de `TESTE2`; o `leia-me.txt` de
  `TESTE2` continua o seu (o item do Mac fica **pendente** por conflito de nome);
- `Pessoal/foto.txt` intacto;
- a aba **Dispositivo** mostra a barra Mirror / outros / livre, com valores estimados (≈).

**Falha se:** algo fora das pastas e itens autorizados for alterado; um arquivo seu na raiz for
substituído ou apagado; o caminho exibido diferir do real.

## M16 — Mudar o destino e remover (1.0.5)

1. Abra `MirrorTeste2` em **Pastas** › **Alterar destino** › **Nova pasta no dispositivo**. Confira os
   caminhos **Atual** e **Novo** e o espaço. Confirme (deixe **Reaproveitar a cópia atual** marcado se o
   dispositivo for APFS).
2. Aguarde **Tudo sincronizado**. Apague um arquivo em `~/MirrorTeste2`.
3. **Mais › Remover do monitoramento…** em `MirrorTeste3`.
4. Ejete o dispositivo (pausando antes), reconecte, retome e reinicie o Mirror.

**Esperado:**
- a nova cópia fica em `/Volumes/TESTE/MirrorTeste2`;
- a cópia antiga em `Mirror/MirrorTeste2` continua completa, inclusive o arquivo apagado no passo 2;
- `Backup/MirrorTeste3` continua no dispositivo;
- depois de reconectar e reiniciar, os destinos continuam os mesmos.

**Falha se:** a cópia antiga for alterada, movida ou apagada; um destino for esquecido.

## M17 — Pasta com arquivos, conflito e cancelamento (1.0.6)

1. **Cancelar:** **Adicionar pasta** › `~/MirrorTeste5` › troque entre as opções de local, confira o
   **Resultado** de cada uma e clique em **Cancelar**.
   - Esperado: nada é criado no dispositivo.
2. **Pasta ocupada:** **Adicionar pasta** › `~/MirrorTeste5` › **Escolher pasta existente…** ›
   `Pessoal` › marque **Espelhar diretamente nesta pasta (sem criar uma subpasta)**.
   - Esperado: o aviso com a quantidade de itens e **Usar uma subpasta exclusiva (recomendado)**.
     **Gerenciar esta pasta** fica desativado até você marcar a autorização.
   - Clique em **Usar uma subpasta exclusiva**: o destino vira `Pessoal/MirrorTeste5`. Confirme.
3. **Conflito:** **Adicionar pasta** › `~/MirrorTeste6` › **Escolher pasta existente…** ›
   `MirrorTeste` (a cópia principal) › **Espelhar diretamente nesta pasta**.
   - Esperado: a recusa ("Essa pasta fica dentro da pasta espelhada de MirrorTeste." antes de marcar;
     "Esse destino já é usado por MirrorTeste." depois) e a confirmação desativada.
4. **Finder:** em `MirrorTeste5`, **Mais › Abrir pasta original no Finder** e **Abrir pasta espelhada no
   Finder** abrem a pasta do Mac e a do dispositivo.
5. **Espaço:** durante a primeira cópia de uma pasta grande, a aba **Dispositivo** mostra a parte do
   Mirror crescendo e a **Visão geral** mostra percentual, velocidade e tempo restante.

**Falha se:** algo for criado ao cancelar; uma pasta com arquivos for usada sem a autorização marcada;
`Pessoal/foto.txt` mudar.

## M18 — Trocar de dispositivo (1.0.6)

Requer dois dispositivos de teste (`TESTE` e `TESTE2`) e **nenhum** deles pode ser o seu disco pessoal.
1. Com `TESTE` em uso e **Tudo sincronizado**, conecte `TESTE2` e um pen-drive qualquer.
   - Esperado: nada muda neles.
2. **Dispositivo › Trocar dispositivo** › `TESTE2`.
   - Esperado: todas as pastas ficam **Aguardando autorização** e nada é copiado para `TESTE2`.
3. **Autorizar…** em uma pasta, com a opção recomendada.
   - Esperado: só ela é copiada; as demais continuam aguardando.
4. **Trocar dispositivo** › `TESTE` de novo.
   - Esperado: as pastas voltam aos destinos anteriores, sem nova autorização, e chegam a **Tudo
     sincronizado** sem recopiar tudo.

**Falha se:** algo for copiado para um dispositivo sem autorização da pasta, ou o pen-drive for alterado.

---

## M19 — Pasta em alteração contínua (1.5.0)

Use uma pasta de teste (nunca uma pasta pessoal) já sincronizada no dispositivo `TESTE`.
1. No Terminal, gere alterações contínuas por 10 minutos dentro dela, por exemplo:
   `for i in {1..600}; do for d in {1..10}; do mkdir -p d$d; echo $i > d$d/f$i.txt; done; sleep 1; done`
   - Esperado: nos primeiros minutos a pasta sincroniza como sempre. Depois de cerca de 6 minutos aparece
     **Em alteração contínua**, com o horário da próxima cópia, e o histórico registra o início.
     As cópias param de acontecer a cada poucos segundos.
2. Enquanto o comando roda, clique em **Sincronizar** na pasta.
   - Esperado: ela é copiada na hora e volta a esperar.
3. Deixe o comando terminar.
   - Esperado: cerca de 2 minutos depois, o histórico registra que as alterações pararam, a pasta é
     copiada e chega a **Tudo sincronizado**, com todos os arquivos no dispositivo.

**Falha se:** algum arquivo deixar de chegar ao dispositivo depois da calma, algo for apagado no destino
sem ter sido apagado no Mac, ou a pasta ficar em alteração contínua com o Mac parado.

---

## Registro de resultados

Versão testada: ______

| Teste | Data | Aprovado? | Observações |
|---|---|---|---|
| M1 | | | |
| M2 | | | |
| M3 | | | |
| M4a | | | |
| M4b | | | |
| M5 | | | |
| M6 | | | |
| M7 | | | |
| M8 | | | |
| M9 | | | |
| M10 | | | |
| M11 | | | |
| M12 | | | |
| M13 | | | |
| M14 | | | |
| M15 | | | |
| M16 | | | |
| M17 | | | |
| M18 | | | |
| M19 | | | |

Ao terminar: remova `~/MirrorTeste*` e a pasta do iCloud usada, se quiser; no dispositivo de teste, as
pastas de cópia e a pasta `Mirror` podem ser apagadas pelo Finder.
