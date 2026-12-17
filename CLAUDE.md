# CLAUDE.md — regras do projeto Mirror

Leia `docs/architecture/ARCHITECTURE.md` antes de mudar qualquer coisa no motor.

## Regras inegociáveis
- 100% offline. Nenhuma rede, telemetria, servidor, conta, nuvem, dependência externa.
- Espelho **unidirecional** Mac → dispositivo. **Nunca** escrever, mover, apagar ou alterar permissões na origem.
- Escrever somente dentro da pasta de cada associação (escolhida pelo usuário; a opção recomendada cria `<volume>/<nome>`, e `<volume>/Mirror/<nome>` fica em "Outros locais") e da área de controle `<volume>/Mirror/.mirror`. No modo explícito de raiz direta, a autorização é limitada aos itens de primeiro nível criados e registrados pelo Mirror, incluindo as subárvores das pastas criadas. Itens preexistentes e nomes em conflito ficam preservados. Toda operação de destino passa por `DestinationGuard` com o contexto restrito da associação (`managedPath`). Nunca a raiz inteira, nunca pastas intermediárias, nunca seguir links, nunca adotar pasta com arquivos sem consentimento (ARCHITECTURE D22–D25).
- **A indisponibilidade de um dispositivo ou diretório jamais é interpretada como ausência legítima de seus arquivos** (ARCHITECTURE §1). Falha de leitura, pasta indisponível, permissão negada, arquivo *dataless*, destino ejetado/desconectado/sem resposta **nunca** viram exclusão.
- Ejeção normal do destino: exigir pausa global e término da operação em curso (`UnmountApproval`). Recusar com orientação quando necessário. Remoção física e desmontagem forçada podem contornar essa aprovação.
- Exclusões em massa passam pela barreira (`MassDeletionPolicy`).
- Identidade do destino = UUID do volume + token do marcador. Nunca nome/caminho.
- Sem versionamento, sem snapshots, sem formatos proprietários, sem compressão.
- Cópia: temporário em `.mirror/tmp` + `rename(2)` atômico. Uma cópia íntegra nunca é substituída por uma parcial.
- Não usar o `rsync` do sistema (openrsync apaga destino quando subdiretório da origem fica ilegível — ver ARCHITECTURE §5).

## Testes
- `scripts/test.sh` (Swift Testing; XCTest não existe sem Xcode).
- **Isolamento total é regra permanente e inegociável.** Nenhum teste, medição ou script de desenvolvimento pode criar, alterar ou apagar dados reais do usuário, nem usá-los como entrada. Isso inclui:
  - preferências reais: `~/Library/Preferences/local.mirror.Mirror.plist` e qualquer outro arquivo em `~/Library/Preferences`;
  - configuração, banco e logs reais: `~/Library/Application Support/Mirror`;
  - arquivos pessoais;
  - `/Volumes/NVMe` e qualquer dispositivo real.
- Cada teste usa um diretório temporário próprio (removido ao final) para origem, suporte, banco, configuração **e preferências**. Preferências: `UserDefaults(suiteName: <caminho absoluto dentro do diretório temporário>)`; nunca `.standard` nem nome de domínio simples (o `cfprefsd` grava esses em `~/Library/Preferences`).
- O serviço em teste só enxerga volumes simulados (`VolumeList`). Destino: diretórios temporários ou imagens `hdiutil` descartáveis montadas com `-nobrowse`. Desmontagens só dessas imagens.
- Proibido sem autorização explícita do usuário: ejetar ou desconectar discos reais, repouso, reinício ou desligamento do Mac, instalar o app.
- Ao terminar uma bateria, conferir que não sobrou resíduo: imagens montadas (`hdiutil info`), diretórios `mirror-*` no temporário, arquivos novos em `~/Library/Preferences`.
- Ao relatar contagens, use a linha `Test run with N tests` e conte separadamente aprovados (`✔ Test`, exceto a linha-resumo), pulados (`➜`) e falhas (`✘`).
- Não afirmar que um teste manual/de hardware foi executado se não foi.

## Código
- Núcleo em `sources/mirror-core` (sem SwiftUI). Regras de exibição em `sources/mirror-presentation`. App em `sources/mirror`. Organização em `docs/development/DEVELOPMENT.md`; não crie subpastas com um arquivo só. UI nunca faz E/S de arquivos.
- Estado do serviço confinado à fila `control`; E/S na fila `worker` (uma operação por vez no destino).
- Textos de interface em português brasileiro, sem jargão técnico; detalhes técnicos vão ao log técnico.
- Atualize `docs/` e `CHANGELOG.md` junto com o código.

## Build
- `scripts/build-app.sh` → `build/Mirror.app` (assinatura ad-hoc). Sem Xcode.
- `scripts/make-dmg.sh` → `dist/Mirror-<versão>.dmg` (empacota e verifica o mesmo `build/Mirror.app`). Usa o Finder da sessão gráfica para gravar o layout da janela de instalação na imagem temporária.
