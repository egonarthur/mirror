# Compilação, empacotamento e distribuição

Guia para quem instala e usa o app, sem Terminal: [../GUIA.md](../GUIA.md).

## Requisitos
- macOS 14+ em Apple Silicon.
- Command Line Tools (`xcode-select --install`). **Xcode não é necessário.**

## Gerar o aplicativo e o instalador
```sh
scripts/build-app.sh              # → build/Mirror.app (release, arm64, assinatura estável ou ad hoc)
scripts/make-dmg.sh               # → dist/Mirror-<versão>.dmg (+ .sha256)
scripts/make-dmg.sh --rebuild     # recompila antes de empacotar
```
A versão fica em `scripts/build-app.sh` (`VERSION=`) e vai para `CFBundleShortVersionString`. O nome do
DMG é sempre a versão **lida do bundle compilado**.

`build-app.sh` compila, monta o bundle (`Info.plist`, ícone gerado por `scripts/make-icon.swift`) e o
assina com *hardened runtime*. A arte original fica em `sources/mirror/resources/AppIcon.png`.
O gerador trata a margem preta como transparente e preserva as sombras internas. O app empacotado
e o instalador usam o mesmo `AppIcon.icns`. O SwiftPM usa o PNG diretamente durante o desenvolvimento.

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

**Janela de instalação.** O fundo (`scripts/make-dmg-background.swift`) usa o ícone do volume
para desenhar a marca no cabeçalho escuro. A área clara abaixo da instrução mantém os nomes
legíveis. O Finder desenha os dois ícones arrastáveis, alinhados com a seta central.
Para gravar o fundo, o tamanho e a posição dos ícones na imagem, `make-dmg.sh` usa o Finder da sessão
gráfica (AppleScript; na primeira vez o macOS pede a permissão de Automação para o Terminal) sobre a
imagem temporária, nunca sobre outra pasta. Como o Finder descarta o ícone do volume ao gravar o layout,
o script o reaplica em seguida. O DMG final é conferido: sem o layout gravado ou sem o ícone do volume,
ele é recusado.

## Instalar e atualizar
Sem Terminal: abrir o DMG e arrastar o Mirror para Aplicativos (GUIA §1 e §14). Configuração,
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
| *Ad hoc* (sem certificado no chaveiro) | nenhum | nenhum | permissões podem ser pedidas após cada atualização |
| Certificado autoassinado "Mirror - assinatura local" (**usado automaticamente** quando está no chaveiro) | nenhum | criar uma vez (abaixo). Se o certificado for perdido, a próxima atualização volta a pedir permissões uma vez | vale só para este Mac; não remove o aviso do Gatekeeper em DMGs baixados |
| Certificado "Apple Development" (conta Apple gratuita) | nenhum | gerado pelo Xcode, que não está instalado; expira em 1 ano | mesmo efeito para o TCC; não serve para distribuição a terceiros |
| "Developer ID Application" + notarização | Apple Developer Program, US$ 99/ano | conta paga; notarização envia o app à Apple pela internet a cada versão | única opção sem aviso do Gatekeeper em qualquer Mac. Contraria o princípio 100% offline apenas no momento do empacotamento, nunca no uso |

**Como fica a escolha.** `build-app.sh` assina com o certificado "Mirror - assinatura local" se ele estiver
no chaveiro de login, e *ad hoc* se não estiver. `MIRROR_SIGN_IDENTITY="Outro nome"` escolhe outro
certificado. A mensagem "› Assinando com o certificado…" ou "› Assinando (ad hoc)…" mostra qual foi usado.

**Criar o certificado (uma vez, offline).** Certificado autoassinado de 10 anos, só para assinatura de
código; a chave privada fica apenas no chaveiro de login:
```sh
D=$(mktemp -d) && cd "$D"
cat > cfg.cnf <<'CNF'
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = Mirror - assinatura local
[ext]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
subjectKeyIdentifier = hash
CNF
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config cfg.cnf -keyout key.pem -out cert.pem
P=$(/usr/bin/openssl rand -hex 16)
/usr/bin/openssl pkcs12 -export -inkey key.pem -in cert.pem -name "Mirror - assinatura local" -out m.p12 -passout pass:$P
security import m.p12 -k ~/Library/Keychains/login.keychain-db -P "$P" -T /usr/bin/codesign
rm -P key.pem m.p12; cd / && rm -rf "$D"
security find-identity -p codesigning                # deve listar "Mirror - assinatura local"
```
O certificado não precisa ser marcado como confiável: o macOS associa as permissões ao certificado em si,
não a uma cadeia de confiança. Cópia de segurança: Acesso às Chaves › exportar o item como .p12.
Ao trocar de *ad hoc* para certificado, as permissões são pedidas **uma última vez**. Depois, permanecem
enquanto o mesmo certificado for usado.

**Verificado (1.6.0):** com o certificado no chaveiro, `build-app.sh` assina sem pedir senha, `codesign
--verify --strict` aceita a assinatura e o requisito designado fica
`identifier "local.mirror.Mirror" and certificate leaf = H"…"`, sem o hash do executável.
`security find-identity` mostra `CSSMERR_TP_NOT_TRUSTED`; isso é esperado e não impede a assinatura.
**Ainda não verificado:** que as permissões continuam valendo entre duas versões instaladas com o mesmo
certificado. Para conferir, instale duas versões seguidas.

## Desinstalar
Passo a passo para o usuário: [GUIA §15](../GUIA.md#15-desinstalar). Para desenvolvimento, além disso:
`tccutil reset All local.mirror.Mirror` remove as permissões concedidas. As cópias no dispositivo
continuam como pastas comuns; `Mirror/.mirror` (marcador e temporários) pode ser apagada.

## Executar sem empacotar
`swift run Mirror` funciona para desenvolvimento, mas sem bundle as notificações e a abertura no
login ficam indisponíveis.
