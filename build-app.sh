#!/usr/bin/env bash
# Compila Lienzo y arma Lienzo.app en ./build
# Requisitos: macOS 14+ y Xcode 15+ (o las Command Line Tools con Swift 5.9+).
set -euo pipefail
cd "$(dirname "$0")"

CONFIG="${1:-release}"
APP="build/Lienzo.app"

echo "▸ Compilando ($CONFIG)…"
swift build -c "$CONFIG"
BIN="$(swift build -c "$CONFIG" --show-bin-path)/Lienzo"

echo "▸ Armando $APP…"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Lienzo"
cp Support/Info.plist "$APP/Contents/Info.plist"

echo "▸ Firmando (ad-hoc)…"
codesign --force --deep --sign - "$APP"

echo "✓ Listo: $APP"
echo "  Ábrela con:  open \"$APP\""
echo "  O instálala: cp -R \"$APP\" /Applications/"
