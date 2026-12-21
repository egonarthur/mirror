#!/bin/zsh
# Builds Mirror.app (release, arm64) without Xcode and signs it.
# Usage: scripts/build-app.sh [version]        → build/Mirror.app
#        scripts/build-app.sh --install        → also copies to /Applications (replacing the old copy)
# Signature: the certificate "Mirror - assinatura local" when it is in the keychain (see docs/development/BUILD.md),
# otherwise ad hoc. MIRROR_SIGN_IDENTITY="Nome" chooses another certificate. With the same certificate in every
# build, macOS recognizes updates as the same app and keeps the permissions granted (Documentos, Mesa, volumes
# removíveis); an ad hoc signature changes with every build, and macOS may ask again.
set -euo pipefail
cd "$(dirname "$0")/.."

INSTALL=0
VERSION="1.6.9"
for arg in "$@"; do
  case "$arg" in
    --install) INSTALL=1 ;;
    *) VERSION="$arg" ;;
  esac
done
BUILD_NUMBER=$(date +%Y%m%d%H%M)
OUT=build
APP="$OUT/Mirror.app"

echo "› Compilando (release, arm64)…"
swift build -c release --arch arm64
BIN=$(swift build -c release --arch arm64 --show-bin-path)/Mirror
[[ -x "$BIN" ]] || { echo "Falha na compilação"; exit 1; }

echo "› Montando $APP…"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Mirror"
# Remove the debug map (STABS: absolute paths of the build machine, such as /Users/<name>/...) and the
# local symbols, which only name internal functions in crash reports. Code and behavior are unchanged; the
# executable is about half the size (1.6.0: 6.2 MB → 3.1 MB).
strip -S -x "$APP/Contents/MacOS/Mirror"
sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD_NUMBER/" sources/mirror/resources/Info.plist > "$APP/Contents/Info.plist"
plutil -lint "$APP/Contents/Info.plist" >/dev/null

echo "› Gerando ícone…"
ICONTMP=$(mktemp -d)
swift scripts/make-icon.swift "$ICONTMP" >/dev/null
iconutil -c icns "$ICONTMP/AppIcon.iconset" -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf "$ICONTMP"

LOCAL_IDENTITY="Mirror - assinatura local"
IDENTITY="${MIRROR_SIGN_IDENTITY:-}"
if [[ -z "$IDENTITY" ]] && security find-identity -p codesigning 2>/dev/null | grep -qF "\"$LOCAL_IDENTITY\""; then
  IDENTITY="$LOCAL_IDENTITY"
fi
IDENTITY="${IDENTITY:--}"
if [[ "$IDENTITY" == "-" ]]; then echo "› Assinando (ad hoc)…"; else echo "› Assinando com o certificado \"$IDENTITY\"…"; fi
codesign --force --sign "$IDENTITY" --options runtime --timestamp=none "$APP"
codesign --verify --strict "$APP"

echo "✓ $APP ($VERSION, build $BUILD_NUMBER)"

if [[ $INSTALL == 1 ]]; then
  if pgrep -x Mirror >/dev/null; then
    echo "› Encerrando a versão em execução…"
    osascript -e 'tell application "Mirror" to quit' >/dev/null 2>&1 || true
    sleep 2
  fi
  echo "› Instalando em /Applications…"
  rm -rf /Applications/Mirror.app
  cp -R "$APP" /Applications/
  echo "✓ Instalado em /Applications/Mirror.app"
fi
