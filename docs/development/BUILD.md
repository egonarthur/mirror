# Compilação, empacotamento e distribuição

Guia para quem instala e usa o app, sem Terminal: [../GUIA.md](../GUIA.md).

## Requisitos
- macOS 14+ em Apple Silicon.
- Command Line Tools (`xcode-select --install`). **Xcode não é necessário.**

## Gerar o aplicativo e o instalador
```sh
scripts/build-app.sh              # → build/Mirror.app (release, arm64, assinatura ad hoc)
scripts/make-dmg.sh               # → dist/Mirror-<versão>.dmg (+ .sha256)
scripts/make-dmg.sh --rebuild     # recompila antes de empacotar
```
A versão fica em `scripts/build-app.sh` (`VERSION=`) e vai para `CFBundleShortVersionString`. O nome do
DMG é sempre a versão **lida do bundle compilado**.

`build-app.sh` compila, monta o bundle (`Info.plist`, ícone gerado por `scripts/make-icon.swift`) e o
assina com *hardened runtime*.

`make-dmg.sh` faz, nesta ordem:
1. Recompila se `build/Mirror.app` faltar ou se algum arquivo de `sources/`, `Package.swift` ou dos scripts
   de build for mais novo que o executável. Recusa um bundle cuja versão difira da do código.
2. Verifica o bundle:
   - assinatura válida;
   - executável arm64;
   - exatamente 4 arquivos (`Info.plist`, executável, `AppIcon.icns`, `CodeResources`);
   - apenas bibliotecas do sistema (`otool -L`);
   - nenhuma ferramenta de desenvolvimento no executável (`--render-screens` e `MIRROR_TRACE` são
     compiladas só em DEBUG).
3. Monta a imagem com `Mirror.app`, um atalho para `/Applications` e o ícone do volume
   (`.VolumeIcon.icns`), comprimida (UDZO), em HFS+ para ser aberta em qualquer Mac.
4. Verifica o DMG final:
   - `hdiutil verify`;
   - monta em modo somente leitura fora de `/Volumes`;
   - confere o conteúdo visível (`Applications`, `Mirror.app`) e o atalho;
   - confere que o app dentro do DMG tem a **mesma assinatura (CDHash)**, o mesmo executável (SHA-256)
     e a mesma versão do `build/Mirror.app` validado.
5. Grava `dist/Mirror-<versão>.dmg.sha256`.

O processo é repetível: o mesmo código gera o mesmo app e a mesma lista de conteúdo. O arquivo `.dmg`
não é idêntico byte a byte entre execuções, porque `hdiutil` grava datas e identificadores próprios. A
correspondência que importa, a do app, é verificada pelo CDHash.

**Janela de instalação.** O fundo (`scripts/make-dmg-background.swift`) segue a identidade do app: tela
clara, linhas finas, seta com o gradiente metálico das barras de progresso e a legenda "Arraste o Mirror
para Aplicativos". A tela fica clara porque o Finder escreve os nomes dos ícones em texto escuro sobre ela.
Para gravar o fundo, o tamanho e a posição dos ícones na imagem, `make-dmg.sh` usa o Finder da sessão
gráfica (AppleScript; na primeira vez o macOS pede a permissão de Automação para o Terminal) sobre a
imagem temporária, nunca sobre outra pasta. Como o Finder descarta o ícone do volume ao gravar o layout,
o script o reaplica em seguida. O DMG final é conferido: sem o layout gravado ou sem o ícone do volume,
ele é recusado.

## Instalar e atualizar
Sem Terminal: abrir o DMG e arrastar o Mirror para Aplicativos (GUIA §1 e §13). Configuração,
histórico e pendências ficam em `~/Library/Application Support/Mirror/`; preferências em
`~/Library/Preferences/local.mirror.Mirror.plist`; a identidade do dispositivo no próprio dispositivo
(`Mirror/.mirror/volume.json`). Substituir o bundle não toca nenhum deles. Ao reabrir, o app faz uma
reconciliação completa: compara metadados, recopia só o que difere e não refaz a primeira cópia.

Atalho de desenvolvimento: `scripts/build-app.sh --install` (encerra a versão aberta e substitui
`/Applications/Mirror.app`).

**Gatekeeper.** Um DMG gerado e aberto neste Mac não recebe o atributo de quarentena e abre direto. Um
DMG baixado ou recebido por AirDrop recebe esse atributo. Como o app não é notarizado, o macOS pede
uma liberação única em Ajustes do Sistema › Privacidade e Segurança › **Abrir Mesmo Assim**.

## Assinatura estável e permissões do macOS (TCC)

**Por que as permissões podem ser pedidas de novo.** O macOS associa as permissões (Documentos, Mesa,
volumes removíveis) ao *requisito designado* da assinatura do app:
- com assinatura *ad hoc* (padrão), esse requisito é o próprio hash do executável. Cada compilação muda
  o hash, então o macOS vê o app atualizado como outro app e pode pedir as permissões de novo;
- com um certificado, o requisito passa a ser "identificador `local.mirror.Mirror` + este certificado".
  Isso vale para todas as versões futuras assinadas com o mesmo certificado, e as permissões são mantidas.

**Opções:**

| Opção | Custo | Requisitos | Limitações |
|---|---|---|---|
| *Ad hoc* (atual) | nenhum | nenhum | permissões podem ser pedidas após cada atualização |
| Certificado autoassinado de "Assinatura de Código" (Acesso às Chaves › Assistente de Certificado › Criar um Certificado, tipo *Assinatura de Código*) | nenhum | criar uma vez e guardar com cuidado (exportar .p12 como cópia de segurança). Se o certificado for perdido, a próxima atualização volta a pedir permissões uma vez | vale só para este Mac e para quem confiar no certificado; não remove o aviso do Gatekeeper em DMGs baixados |
| Certificado "Apple Development" (conta Apple gratuita) | nenhum | gerado pelo Xcode, que não está instalado; expira em 1 ano | mesmo efeito para o TCC; não serve para distribuição a terceiros |
| "Developer ID Application" + notarização | Apple Developer Program, US$ 99/ano | conta paga; notarização envia o app à Apple pela internet a cada versão | única opção sem aviso do Gatekeeper em qualquer Mac. Contraria o princípio 100% offline apenas no momento do empacotamento, nunca no uso |

Uso, com o certificado no chaveiro de login:
```sh
security find-identity -v -p codesigning           # nome exato do certificado
MIRROR_SIGN_IDENTITY="Nome do certificado" scripts/make-dmg.sh --rebuild
```
Ao trocar de *ad hoc* para certificado, as permissões são pedidas **uma última vez**. Depois, permanecem
enquanto o mesmo certificado for usado.

> **Não verificado:** a assinatura com certificado próprio e a manutenção das permissões entre
> atualizações não foram testadas, porque nenhum certificado foi criado no chaveiro do usuário.

## Desinstalar
1. Ajustes › desative a abertura no login; encerre pelo menu ("Encerrar o Mirror").
2. Apague `/Applications/Mirror.app`.
3. (Opcional) apague `~/Library/Application Support/Mirror/` e `~/Library/Preferences/local.mirror.Mirror.plist`.
4. (Opcional) remova as permissões concedidas: `tccutil reset All local.mirror.Mirror`.

Os arquivos no dispositivo continuam em `<dispositivo>/Mirror/` como pastas comuns. A subpasta oculta
`.mirror` (marcador e temporários) pode ser apagada.

## Executar sem empacotar
`swift run Mirror` funciona para desenvolvimento, mas sem bundle as notificações e a abertura no
login ficam indisponíveis.
