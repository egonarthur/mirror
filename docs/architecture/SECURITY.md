# Segurança e integridade

Como o Mirror protege a origem, o dispositivo de destino e a própria cópia. Estado da versão 1.5.0.
As decisões citadas (D*n*) estão em [ARCHITECTURE.md](ARCHITECTURE.md#7-decisões-arquiteturais).

Ordem de prioridade: **integridade da origem > dados do dispositivo fora das áreas autorizadas >
integridade do espelho > disponibilidade > velocidade**.

## Modelo de ameaças

O Mirror protege contra **falhas e enganos**, não contra um atacante com acesso à conta do usuário:

| Coberto | Não coberto |
|---|---|
| Disco removido, ejetado, cheio, travado ou somente leitura | Processo malicioso com os mesmos privilégios do usuário |
| Outro disco com o mesmo nome ou herdando o mesmo ponto de montagem e `st_dev` | Alteração adversarial simultânea entre duas chamadas do sistema (D27) |
| Links simbólicos criados no destino (à mão ou em outro computador) | Defeito do sistema de arquivos ou do hardware do dispositivo |
| Pasta de origem ilegível, ausente, substituída ou com arquivos só na nuvem | Conteúdo apagado de propósito no Mac (é espelhado; não há versões) |
| Configuração ou banco local corrompidos | Criptografia dos dados no dispositivo (use um volume criptografado do macOS) |
| Encerramento abrupto, repouso, falta de energia | |

## 1. Origem: somente leitura

- A origem é listada com `readdir` + `fstatat`/`lstat` e lida com `open(O_RDONLY)`. Nenhuma chamada de
  escrita, `chmod`, `rename`, `unlink` ou `setxattr` recebe um caminho de origem.
- Toda escrita passa por `DestinationOps`, que só recebe caminhos do destino e os valida com
  `DestinationGuard`. A API usa caminhos absolutos: a proteção vem da guarda, não de tipos.
- Arquivos *dataless* (iCloud, Dropbox) nunca são materializados: a leitura não força download.
- Os testes conferem por SHA-256, tipo, tamanho, data, modo e flags que a origem fica idêntica depois de
  cada cenário, inclusive em todas as rodadas da simulação adversarial.

### Pastas de origem aceitas (`SourceValidator`)

Recusadas: `/`; a raiz de qualquer volume; pastas de sistema (`/System`, `/Library`, `/usr`, `/bin`,
`/sbin`, `/private`, `/Applications`, `/opt`, `/cores`, `/dev`, `/Volumes` fora de um volume externo);
pastas no próprio dispositivo de destino; a mesma pasta, uma pasta dentro ou contendo outra já
espelhada; pastas sem permissão de leitura. O caminho é canonizado (`realpath`), então um link
simbólico escolhido como origem vira a pasta real. Pastas homônimas recebem nomes distintos no destino
(`Projetos`, `Projetos (2)`).

## 2. Dispositivo: nada sem autorização

Conectar um disco não autoriza nada (D26). A autorização tem dois níveis:

1. **Dispositivo** — escolhido pelo usuário. O Mirror cria nele apenas a pasta `Mirror` (ou `Mirror 2`,
   `Mirror 3`… se já existir uma pasta `Mirror` alheia, sem marcador) com a área de controle oculta
   `.mirror`. Nunca formata, particiona ou altera outra coisa.
2. **Associação** (pasta do Mac → local no dispositivo) — cada pasta fica **Aguardando autorização** até
   o usuário escolher o local da cópia e confirmar. Antes disso nada é gravado para ela, nem no marcador.
   Voltar a um dispositivo usado antes restaura apenas as associações que o marcador dele registra para
   esta configuração.

### Onde o Mirror escreve

| Área | Conteúdo |
|---|---|
| `<volume>/Mirror/.mirror/` | Marcador de identidade (`volume.json`), registros do modo raiz e temporários (`tmp/`) |
| Pasta de cada associação | A cópia. Recomendado: pasta nova criada pelo Mirror no primeiro nível (`<volume>/<nome>`). Também: dentro de `Mirror/`, uma pasta existente escolhida (D22) |
| Itens de primeiro nível criados pelo Mirror | Só no modo raiz direta (§4) |

Nada mais. Pastas intermediárias nunca são criadas: a pasta de uma associação é criada com
`mkdirat` **dentro de uma pasta-mãe que já existe**, aberta com `O_NOFOLLOW` e conferida no dispositivo
certo.

### Destinos recusados (`DestinationLayout`, `ManagedFolder.locate`)

- a raiz inteira do volume como pasta gerenciada (o modo raiz direta é outra coisa, ver §4);
- a pasta `Mirror` em si, uma pasta que a contenha, e qualquer coisa dentro de `.mirror`;
- pastas ocultas (nome começando com `.`) e pastas de sistema na raiz (`System Volume Information`,
  `$RECYCLE.BIN`, `RECYCLER`, `lost+found`);
- nome que o formato não aceita (exFAT/FAT: `" * : < > ? \ |`, final em espaço ou ponto; > 255 bytes);
- destino igual, dentro ou contendo o de outra associação, com comparação sem maiúsculas e com
  normalização Unicode (NFC/NFD);
- caminho que passe por link simbólico (o pai canônico precisa coincidir com o pai pedido).

Conferido ao configurar e de novo no início de cada trabalho (`verifyManagedArea`, `locate`).

### Pastas que já têm arquivos

- Nunca adotadas sem consentimento explícito. A tela informa a quantidade de itens e recomenda uma
  subpasta exclusiva. Com o consentimento marcado, a associação entra em **revisão**: toda exclusão nela
  espera confirmação.
- Pasta da associação apagada, recriada ou trocada fora do app (identidade `inode:criação` diferente, D23):
  nada é feito nela até o usuário decidir entre usá-la mesmo assim (exclusões retidas) ou mudar o destino.
- Cópia de um espelhamento anterior da mesma pasta: o app oferece **Reutilizar cópia**, sem adotar nada
  sozinho.
- Remover uma pasta da lista **não** apaga a cópia. Mudar o destino **não** move nem apaga a cópia
  anterior (D25).

## 3. `DestinationGuard`: a última barreira

Cada trabalho recebe um `DestinationContext` restrito à pasta da associação (`managedPath`). **Antes de
cada operação** no destino:

- **Diretório pai** (`verifyDirectory`): `lstat` → é diretório, `st_dev` igual ao do volume validado;
  `realpath` dentro da área da associação (ou exatamente `.mirror` / `.mirror/tmp`). Impede escrever no
  disco interno se `/Volumes/<nome>` deixar de ser ponto de montagem, e impede escapes por links criados
  no destino.
- **Item** (`verifyItem`): o próprio item no mesmo dispositivo, nome válido; a pasta da associação nunca
  é item de exclusão ou movimento.
- **Identidade** (`verifyIdentity`, D12/D21): antes de cada substituição, movimento e exclusão, o token do
  marcador é relido **do próprio dispositivo**. O número do dispositivo e o ponto de montagem podem ser
  herdados por outro disco ligado na mesma porta. Custo medido: ~20 µs por operação.
- Depois da conferência, o `rename(2)` fica preso ao dispositivo (temporário em outro disco falha com
  `EXDEV`) e exclusões usam descritores abertos nele (`openat`/`unlinkat`, `O_NOFOLLOW`).

Links simbólicos são copiados como links, nunca seguidos. Um link no destino onde deveria haver pasta é
removido (o link, não o alvo) e substituído.

## 4. Modo raiz direta (D27)

Opção explícita, **uma associação por dispositivo**, sem outras associações ativas nele. O conteúdo da
pasta do Mac fica solto no primeiro nível do volume. Como a raiz tem arquivos do usuário, a autorização é
por item (`RootOwnership`):

- O Mirror só gerencia itens de primeiro nível **que ele mesmo criou**. Cada um é registrado em
  `.mirror/root-<id>.json` (+ `root-<id>.json.items/`) com nome e identidade (inode + criação + tipo).
  Uma pasta criada delimita sua subárvore.
- Itens preexistentes, nomes em conflito, nomes reservados, links e itens substituídos ficam
  **pendentes**: nunca são adotados, alterados nem apagados.
- Cada instalação é registrada antes (identidade pendente durável) e usa `renameatx_np(RENAME_EXCL)`:
  uma interrupção é reconhecida pela identidade, e um item surgido durante a cópia nunca é substituído.
- Registro ilegível, de outra associação ou de outro token bloqueia o trabalho. Registro corrompido ou
  perdido **nunca amplia** a autorização.

## 5. Identidade do dispositivo

Nome e caminho nunca identificam (D8). Um volume montado só é *o* destino se:

1. UUID do volume == UUID salvo **e** token de `Mirror/.mirror/volume.json` == token salvo; ou
2. volume sem UUID (alguns FAT/exFAT): token igual **e** capacidade total igual.

| Situação | Comportamento |
|---|---|
| Mesmo nome, UUID diferente | Ignorado: "desconectado". Nada é lido para escrita nem alterado nele |
| UUID igual, pasta `Mirror` ou marcador ausente | Atenção: pede confirmação para recriar (não destrutivo) |
| UUID igual, token diferente | "Este dispositivo contém um espelho de outra instalação do Mirror." Nada é feito |
| Marcador presente mas ilegível | "Não foi possível confirmar a identidade." Nada é feito |
| Montado somente leitura | Atenção: protegido contra gravação |
| Disco que não responde | Nenhuma operação até voltar a responder (`DeviceGate`, D17) |

O marcador é gravado de forma atômica (`volume.json.partial` + `F_FULLFSYNC` + `rename`), fora de `tmp/`
para que a limpeza de temporários nunca o alcance.

## 6. Exclusões nunca vêm de falha (ARCHITECTURE §1)

Só uma exclusão **observada na origem**, numa listagem **completa e sem erro**, gera exclusão no espelho.

| Situação | Comportamento |
|---|---|
| Raiz da origem ausente ou ilegível | Pasta "origem indisponível"; **zero** operações |
| Raiz da origem substituída (inode diferente) | Indisponível até o usuário confirmar |
| Subdiretório ilegível (EACCES/EPERM/EIO) | Subárvore desconhecida; nada abaixo dela é apagado; pendência |
| Nome ilegível numa listagem | O item correspondente no destino é protegido |
| Arquivo *dataless* | Pendência informativa; cópia existente preservada |
| Arquivo some durante a cópia | Re-planejado; nada apagado nesse momento |
| Volume de origem desmontado | Pasta indisponível |
| Destino ejetado, desconectado, sem resposta, trocado | Trabalho interrompido; nada é apagado nem "dado como sincronizado" |
| Pasta em alteração contínua (D28) | Escopos adiados, nunca descartados |

É por isso que o `rsync` do sistema não é usado: o openrsync apaga cópias de um subdiretório que ficou
ilegível (ARCHITECTURE §5).

## 7. Barreira de exclusão em massa (`MassDeletionPolicy`)

As exclusões de um trabalho são contadas antes de executar (D7) e retidas se **qualquer** condição valer:

- mais de **1.000** arquivos; ou
- mais de **50%** dos arquivos do espelho da pasta, quando ele tem ao menos **20** arquivos.

Ajustes permite desligar a barreira e escolher 25%, 50% ou 75%. O tamanho do espelho é contado no
próprio espelho, não no banco. Pastas em revisão (configuração restaurada ou pasta com arquivos adotada
com consentimento) retêm **toda** exclusão. Ao reter: estado "Atenção", notificação com quantidade e
pasta, botões **Confirmar exclusões** e **Manter cópias e pausar**.

## 8. Escrita segura

Detalhes em [SYNC_ENGINE.md](SYNC_ENGINE.md#cópia-segura-de-um-arquivo): temporário em `.mirror/tmp` no
mesmo volume, origem estável antes e idêntica depois (tamanho, data, `ctime`, inode), confirmação de
gravação (`F_BARRIERFSYNC` em APFS/HFS+, `F_FULLFSYNC` em exFAT/FAT), `rename(2)` atômico. Sem confirmação
de gravação, nada é instalado. Uma cópia íntegra nunca é substituída por uma parcial. Temporários órfãos
são removidos só dentro de `.mirror/tmp`.

## 9. Ejeção (D20)

O Mirror registra uma aprovação de desmontagem no Disk Arbitration (`UnmountApproval`), consultada antes
de qualquer ejeção normal (Finder, Utilitário de Disco, `diskutil`). Ela só é concedida com a
sincronização **pausada** e sem operação em curso; caso contrário o macOS recebe a recusa e o Mirror
explica o que fazer. Remoção física e desmontagem forçada não passam por aprovação: nesses casos valem
as garantias de §6 e §8.

## 10. Permissões, privacidade e distribuição

- **Sem rede.** Nenhum código usa `URLSession`, `Network` ou sockets; nenhuma dependência externa
  (`Package.swift` só liga `libsqlite3` do sistema). Sem conta, telemetria nem atualização automática.
- App **não** sandbox (D9), sem privilégio de administrador e sem Acesso Total ao Disco. Pastas entram
  pelo seletor nativo; o TCC pede acesso a Mesa, Documentos, Transferências e volumes removíveis na
  primeira vez.
- Nenhum conteúdo de arquivo vai para o log. O log técnico registra caminhos e códigos de erro e fica só
  no Mac (`~/Library/Application Support/Mirror/mirror.sqlite`), com retenção de 30 dias.
- Um único processo, sem agentes, daemons ou itens de segundo plano (D16). Início na sessão só por
  `SMAppService.mainApp`, a pedido do usuário.
- Assinatura com *hardened runtime*: pelo certificado local "Mirror - assinatura local" quando ele está no
  chaveiro (as permissões continuam valendo entre versões), senão *ad hoc* (o TCC associa as permissões ao
  hash do executável e cada versão nova pode pedi-las de novo). A chave privada fica só no chaveiro de
  login, nunca no repositório ([BUILD.md](../development/BUILD.md#assinatura-estável-e-permissões-do-macos-tcc)).
  O app não é notarizado: na primeira abertura de um DMG baixado, o macOS pede **Abrir Mesmo Assim**.
- O executável distribuído não carrega caminhos da máquina de compilação nem símbolos locais
  (`strip -S -x` antes de assinar),
  nem as ferramentas de desenvolvimento (`--render-screens`, `MIRROR_TRACE` existem só em DEBUG).
  `make-dmg.sh` confere isso e que o app dentro do DMG tem o mesmo CDHash do app verificado.
- Cada versão publica o SHA-256 do DMG (`.dmg.sha256`) para conferência do download.
- O repositório não versiona dados reais nem segredos (`.gitignore`): configuração, banco, logs,
  preferências, certificados e chaves.

## 11. Testes de segurança

Isolamento total: nenhum teste toca dados reais, preferências reais ou discos reais
([TESTING.md](../development/TESTING.md#isolamento)). Cobertura principal: subpasta ilegível não apaga
cópias, escape por link bloqueado, guarda recusa outro dispositivo e caminhos fora da área, impostor com
o mesmo nome intocado, outro disco no mesmo caminho e `st_dev` recusado antes de cada operação, destino
na raiz sem alterar nada fora dos itens criados (impressão digital do dispositivo inteiro), barreira de
exclusões, pasta ocupada nunca adotada, origem idêntica após todos os cenários.
