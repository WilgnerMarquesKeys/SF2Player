#!/bin/bash
# Compila o app com Swift Package Manager e monta "Céu na Terra.app" (sem Xcode project).
#
# Variáveis opcionais:
#   ARCHS="x86_64"            só Intel     (padrão: "x86_64 arm64" = Universal)
#   SANDBOX=1                 assina com App Sandbox (padrão: 0 = sem sandbox, para lembrar os .sf2)
set -euo pipefail

EXEC_NAME="SF2Player"            # nome do executável (alvo do SwiftPM)
BUNDLE_NAME="Céu na Terra"       # nome do aplicativo que aparece no Mac
ZIP_NAME="CeuNaTerra-macOS.zip"
ARCHS="${ARCHS:-x86_64 arm64}"
SANDBOX="${SANDBOX:-0}"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="$ROOT/build"
APP_DIR="$BUILD_DIR/$BUNDLE_NAME.app"

cd "$ROOT"
rm -rf "$BUILD_DIR"
mkdir -p "$BUILD_DIR"

ARCH_FLAGS=()
for arch in $ARCHS; do
  ARCH_FLAGS+=(--arch "$arch")
done

echo "==> Compilando ($ARCHS) — alvo mínimo macOS 10.15"
swift build -c release "${ARCH_FLAGS[@]}"

BIN_DIR="$(swift build -c release "${ARCH_FLAGS[@]}" --show-bin-path)"
BIN="$BIN_DIR/$EXEC_NAME"
if [ ! -f "$BIN" ]; then
  echo "ERRO: executável não encontrado em $BIN" >&2
  exit 1
fi

echo "==> Arquiteturas do binário:"
lipo -info "$BIN"
echo "==> Versão mínima do macOS no binário:"
otool -l "$BIN" | grep -A4 -E "LC_BUILD_VERSION|LC_VERSION_MIN_MACOSX" | head -12 || true

echo "==> Montando $BUNDLE_NAME.app"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"
cp "$BIN" "$APP_DIR/Contents/MacOS/$EXEC_NAME"
chmod +x "$APP_DIR/Contents/MacOS/$EXEC_NAME"
cp "$ROOT/Info.plist" "$APP_DIR/Contents/Info.plist"
if [ -f "$ROOT/Resources/AppIcon.icns" ]; then
  cp "$ROOT/Resources/AppIcon.icns" "$APP_DIR/Contents/Resources/AppIcon.icns"
fi
printf "APPL????" > "$APP_DIR/Contents/PkgInfo"

echo "==> Assinando (ad-hoc, sem conta de desenvolvedor)"
if [ "$SANDBOX" = "1" ]; then
  codesign --force --deep --sign - --entitlements "$ROOT/SF2Player.entitlements" "$APP_DIR"
else
  codesign --force --deep --sign - "$APP_DIR"
fi
codesign --verify --verbose=2 "$APP_DIR"

echo "==> Compactando"
( cd "$BUILD_DIR" && ditto -c -k --sequesterRsrc --keepParent "$BUNDLE_NAME.app" "$ZIP_NAME" )
ls -lh "$BUILD_DIR/$ZIP_NAME"

echo "==> Pronto: $BUILD_DIR/$ZIP_NAME"
