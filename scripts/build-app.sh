#!/bin/zsh
# Builds Mirror.app (release, arm64) without Xcode and signs it ad hoc.
# Usage: scripts/build-app.sh [version]        → build/Mirror.app
#        scripts/build-app.sh --install        → also copies to /Applications (replacing the old copy)
#        MIRROR_SIGN_IDENTITY="Nome do certificado" scripts/build-app.sh
#            → signs with a code-signing certificate of your own instead of ad hoc. With the same certificate
#              in every build, macOS recognizes updates as the same app and keeps the permissions granted
#              (Documentos, Mesa, volumes removíveis). Ad hoc signatures change with every build.
set -euo pipefail
cd "$(dirname "$0")/.."

INSTALL=0
VERSION="1.0.6"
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
swift build -c release --arch arm64 2>&1 | grep -E "error|warning: |Compiling|Build complete" || true
BIN=$(swift build -c release --arch arm64 --show-bin-path)/Mirror
[[ -x "$BIN" ]] || { echo "Falha na compilação"; exit 1; }

echo "› Montando $APP…"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Mirror"
# Remove only the debug map (STABS: absolute paths of the build machine). Code, exported symbols and
# behavior are unchanged; it keeps the binary from carrying paths such as /Users/<name>/....
strip -S "$APP/Contents/MacOS/Mirror"
sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD_NUMBER/" sources/mirror/resources/Info.plist > "$APP/Contents/Info.plist"
plutil -lint "$APP/Contents/Info.plist" >/dev/null

echo "› Gerando ícone…"
ICONTMP=$(mktemp -d)
swift scripts/make-icon.swift "$ICONTMP" >/dev/null
iconutil -c icns "$ICONTMP/AppIcon.iconset" -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf "$ICONTMP"

IDENTITY="${MIRROR_SIGN_IDENTITY:--}"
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
