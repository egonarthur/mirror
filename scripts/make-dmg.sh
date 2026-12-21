#!/bin/zsh
# Gera o instalador dist/Mirror-<versão>.dmg a partir de build/Mirror.app e verifica o resultado.
# Uso: scripts/make-dmg.sh             → recompila só se build/Mirror.app faltar ou estiver desatualizado
#      scripts/make-dmg.sh --rebuild   → recompila sempre (scripts/build-app.sh) antes de empacotar
#      MIRROR_SIGN_IDENTITY="…" scripts/make-dmg.sh --rebuild  → idem, assinando com certificado próprio
#
# O DMG contém exatamente o build/Mirror.app verificado (mesmo CDHash), um atalho para /Applications e o
# ícone do volume. Nada é instalado e nenhum script é executado ao abrir o DMG.
set -euo pipefail
cd "$(dirname "$0")/.."

APP=build/Mirror.app
BIN="$APP/Contents/MacOS/Mirror"
REBUILD=0
[[ "${1:-}" == "--rebuild" ]] && REBUILD=1

fail() { echo "✗ $*" >&2; exit 1; }

has_installer_layout() {
  [[ -s "$1/.background/install.tiff" && -s "$1/.DS_Store" ]] &&
    LC_ALL=C grep -aqF 'backgroundImageAlias' "$1/.DS_Store"
}

# 1. Aplicativo atualizado em relação ao código-fonte.
stale() {
  [[ ! -x "$BIN" ]] && return 0
  [[ -n "$(find sources Package.swift scripts/build-app.sh scripts/make-icon.swift -type f -newer "$BIN" -print -quit)" ]]
}
if (( REBUILD )) || stale; then
  scripts/build-app.sh
fi
stale && fail "build/Mirror.app é mais antigo que o código-fonte"

VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist")
BUILD=$(/usr/libexec/PlistBuddy -c "Print :CFBundleVersion" "$APP/Contents/Info.plist")
BUNDLE_ID=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$APP/Contents/Info.plist")
SOURCE_VERSION=$(sed -n 's/^VERSION="\(.*\)"$/\1/p' scripts/build-app.sh)
[[ "$VERSION" == "$SOURCE_VERSION" ]] || fail "build/Mirror.app é a versão $VERSION, mas o código está na $SOURCE_VERSION"

# 2. Verificações do bundle.
echo "› Verificando $APP ($VERSION, build $BUILD)…"
codesign --verify --strict "$APP" || fail "assinatura inválida"
[[ "$(lipo -archs "$BIN")" == *arm64* ]] || fail "executável sem arm64"
EXPECTED=$'Contents/Info.plist\nContents/MacOS/Mirror\nContents/Resources/AppIcon.icns\nContents/_CodeSignature/CodeResources'
ACTUAL=$(cd "$APP" && find . -type f -o -type l | sed 's|^\./||' | LC_ALL=C sort)
[[ "$ACTUAL" == "$EXPECTED" ]] || fail "conteúdo inesperado no bundle:"$'\n'"$ACTUAL"
# Somente bibliotecas do sistema (nenhuma dependência externa).
EXTERNAL=$(otool -L "$BIN" | tail -n +2 | awk '{print $1}' | grep -vE '^(/usr/lib/|/System/Library/)' || true)
[[ -z "$EXTERNAL" ]] || fail "dependências fora do sistema: $EXTERNAL"
# Ferramentas de desenvolvimento são compiladas só em DEBUG.
for marker in "--render-screens" "MIRROR_TRACE"; do
  if strings -a "$BIN" | grep -qF -- "$marker"; then fail "o executável contém '$marker' (ferramenta de desenvolvimento)"; fi
done
CDHASH=$(codesign -dvvv "$APP" 2>&1 | sed -n 's/^CDHash=//p')
BIN_SHA=$(shasum -a 256 "$BIN" | awk '{print $1}')

# 3. Montagem do DMG.
mkdir -p dist
OUT="dist/Mirror-$VERSION.dmg"
WORK=$(cd "$(mktemp -d)" && pwd -P)   # caminho canônico (/private/var/…), como o hdiutil informa
MNT=""
cleanup() {
  # Desmonta tudo o que estiver montado na pasta de trabalho (inclusive uma montagem não reconhecida).
  mount | awk -v w="$WORK/" 'index($3, w) == 1 {print $3}' | while read -r m; do
    hdiutil detach "$m" -quiet -force >/dev/null 2>&1 || true
  done
  rm -rf "$WORK"
}
trap cleanup EXIT

echo "› Preparando o conteúdo…"
STAGE="$WORK/stage"
mkdir -p "$STAGE"
ditto "$APP" "$STAGE/Mirror.app"
ln -s /Applications "$STAGE/Applications"
cp "$APP/Contents/Resources/AppIcon.icns" "$STAGE/.VolumeIcon.icns"
mkdir "$STAGE/.background"
swift scripts/make-dmg-background.swift "$STAGE/.background/install.tiff" "$STAGE/.VolumeIcon.icns"

echo "› Criando a imagem…"
hdiutil create -quiet -volname "Mirror" -srcfolder "$STAGE" -fs HFS+ -format UDRW -ov "$WORK/rw.dmg"
attach() { # imagem, opções… → ponto de montagem (fora de /Volumes, invisível no Finder)
  local img="$1"; shift
  hdiutil attach "$img" -nobrowse -noautoopen -mountrandom "$WORK" "$@" -plist \
    | plutil -extract system-entities xml1 -o - - | sed -n 's|.*<string>\('"$WORK"'/[^<]*\)</string>.*|\1|p' | head -1
}
MNT=$(attach "$WORK/rw.dmg" -noverify)
[[ -d "$MNT" ]] || fail "não foi possível montar a imagem temporária"
# Ícone próprio do volume (atributo "custom icon" na raiz) e nenhum resíduo do sistema.
xattr -wx com.apple.FinderInfo "0000000000000000040000000000000000000000000000000000000000000000" "$MNT"
chflags hidden "$MNT/.background"
echo "› Organizando a janela de instalação…"
osascript - "$MNT" <<'APPLESCRIPT'
on run argv
    set volumeRoot to POSIX file (item 1 of argv) as alias
    set artwork to POSIX file ((item 1 of argv) & "/.background/install.tiff") as alias
    tell application "Finder"
        open volumeRoot
        set installerWindow to container window of folder volumeRoot
        set current view of installerWindow to icon view
        set toolbar visible of installerWindow to false
        set statusbar visible of installerWindow to false
        set bounds of installerWindow to {160, 120, 720, 468}
        tell icon view options of installerWindow
            set arrangement to not arranged
            set icon size to 96
            set text size to 13
            set background picture to artwork
        end tell
        set extension hidden of item "Mirror.app" of folder volumeRoot to true
        set position of item "Mirror.app" of folder volumeRoot to {140, 185}
        set position of item "Applications" of folder volumeRoot to {420, 185}
        -- Keep packaging artwork out of view even when Finder shows hidden items.
        set position of item ".background" of folder volumeRoot to {720, 89}
        update folder volumeRoot
        delay 1
        close installerWindow
    end tell
end run
APPLESCRIPT
for attempt in {1..60}; do
  has_installer_layout "$MNT" && break
  sleep 0.25
done
has_installer_layout "$MNT" || fail "o Finder não salvou o layout da janela"
rm -rf "$MNT/.fseventsd" "$MNT/.Trashes" "$MNT/.Spotlight-V100"
# O Finder descarta o ícone do volume ao gravar o layout: reaplica o arquivo e o atributo "custom icon".
cp "$APP/Contents/Resources/AppIcon.icns" "$MNT/.VolumeIcon.icns"
xattr -wx com.apple.FinderInfo "0000000000000000040000000000000000000000000000000000000000000000" "$MNT"
hdiutil detach "$MNT" -quiet
MNT=""

echo "› Comprimindo…"
FINAL="$WORK/Mirror-$VERSION.dmg"
hdiutil convert -quiet "$WORK/rw.dmg" -format UDZO -imagekey zlib-level=9 -o "$FINAL"

# 4. Verificação do DMG final.
echo "› Verificando $OUT…"
hdiutil verify -quiet "$FINAL" || fail "soma de verificação interna do DMG inválida"
MNT=$(attach "$FINAL" -readonly)
[[ -d "$MNT" ]] || fail "o DMG não monta"
VISIBLE=$(ls "$MNT" | LC_ALL=C sort | tr '\n' ' ')
[[ "$VISIBLE" == "Applications Mirror.app " ]] || fail "conteúdo visível inesperado: $VISIBLE"
[[ "$(readlink "$MNT/Applications")" == "/Applications" ]] || fail "atalho para Aplicativos inválido"
has_installer_layout "$MNT" || fail "layout de instalação incompleto"
cmp -s "$MNT/.VolumeIcon.icns" "$APP/Contents/Resources/AppIcon.icns" || fail "ícone do volume ausente"
[[ "$(xattr -px com.apple.FinderInfo "$MNT" 2>/dev/null | tr -d ' \n' | cut -c17-18)" == "04" ]] || fail "volume sem o atributo de ícone personalizado"
HIDDEN=$(ls -A "$MNT" | grep '^\.' | grep -vxE '\.VolumeIcon\.icns|\.fseventsd|\.DS_Store|\.background' | tr '\n' ' ' || true)
[[ -z "$HIDDEN" ]] || fail "arquivos ocultos inesperados: $HIDDEN"
codesign --verify --strict "$MNT/Mirror.app" || fail "assinatura inválida dentro do DMG"
[[ "$(codesign -dvvv "$MNT/Mirror.app" 2>&1 | sed -n 's/^CDHash=//p')" == "$CDHASH" ]] || fail "o app do DMG difere de build/Mirror.app"
[[ "$(shasum -a 256 "$MNT/Mirror.app/Contents/MacOS/Mirror" | awk '{print $1}')" == "$BIN_SHA" ]] || fail "executável difere"
[[ "$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$MNT/Mirror.app/Contents/Info.plist")" == "$VERSION" ]] || fail "versão difere"
hdiutil detach "$MNT" -quiet
MNT=""

mv -f "$FINAL" "$OUT"
(cd dist && shasum -a 256 "Mirror-$VERSION.dmg" > "Mirror-$VERSION.dmg.sha256")
SIZE=$(du -h "$OUT" | awk '{print $1}')
echo "✓ $OUT ($SIZE) — Mirror $VERSION (build $BUILD, $BUNDLE_ID), CDHash $CDHASH"
echo "  SHA-256: $(awk '{print $1}' "dist/Mirror-$VERSION.dmg.sha256")"
