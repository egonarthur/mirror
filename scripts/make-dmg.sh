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
ACTUAL=$(cd "$APP" && find . -type f -o -type l | sed 's|^\./||' | sort)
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
rm -rf "$MNT/.fseventsd" "$MNT/.Trashes" "$MNT/.Spotlight-V100" "$MNT/.DS_Store"
hdiutil detach "$MNT" -quiet
MNT=""

echo "› Comprimindo…"
rm -f "$OUT"
hdiutil convert -quiet "$WORK/rw.dmg" -format UDZO -imagekey zlib-level=9 -o "$OUT"

# 4. Verificação do DMG final.
echo "› Verificando $OUT…"
hdiutil verify -quiet "$OUT" || fail "soma de verificação interna do DMG inválida"
MNT=$(attach "$OUT" -readonly)
[[ -d "$MNT" ]] || fail "o DMG não monta"
VISIBLE=$(ls "$MNT" | sort | tr '\n' ' ')
[[ "$VISIBLE" == "Applications Mirror.app " ]] || fail "conteúdo visível inesperado: $VISIBLE"
[[ "$(readlink "$MNT/Applications")" == "/Applications" ]] || fail "atalho para Aplicativos inválido"
HIDDEN=$(ls -A "$MNT" | grep '^\.' | grep -vxE '\.VolumeIcon\.icns|\.fseventsd' | tr '\n' ' ' || true)
[[ -z "$HIDDEN" ]] || fail "arquivos ocultos inesperados: $HIDDEN"
codesign --verify --strict "$MNT/Mirror.app" || fail "assinatura inválida dentro do DMG"
[[ "$(codesign -dvvv "$MNT/Mirror.app" 2>&1 | sed -n 's/^CDHash=//p')" == "$CDHASH" ]] || fail "o app do DMG difere de build/Mirror.app"
[[ "$(shasum -a 256 "$MNT/Mirror.app/Contents/MacOS/Mirror" | awk '{print $1}')" == "$BIN_SHA" ]] || fail "executável difere"
[[ "$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$MNT/Mirror.app/Contents/Info.plist")" == "$VERSION" ]] || fail "versão difere"
hdiutil detach "$MNT" -quiet
MNT=""

(cd dist && shasum -a 256 "Mirror-$VERSION.dmg" > "Mirror-$VERSION.dmg.sha256")
SIZE=$(du -h "$OUT" | awk '{print $1}')
echo "✓ $OUT ($SIZE) — Mirror $VERSION (build $BUILD, $BUNDLE_ID), CDHash $CDHASH"
echo "  SHA-256: $(awk '{print $1}' "dist/Mirror-$VERSION.dmg.sha256")"
