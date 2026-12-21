#!/usr/bin/env bash
# Compila Lienzo y arma Lienzo.app en ./build
# Requisitos: macOS 14+ y Xcode 15+ completo (las Command Line Tools solas no bastan).
set -euo pipefail
cd "$(dirname "$0")"

CONFIG="${1:-release}"

# SwiftUI usa macros (@State) cuyo complemento solo viene con Xcode completo,
# no con las Command Line Tools.
DEV_DIR="$(xcode-select -p 2>/dev/null || true)"
if [[ "${DEV_DIR}" != *".app/Contents/Developer"* ]]; then
  echo "✗ Lienzo necesita Xcode completo (ahora se usa: ${DEV_DIR:-nada})."
  echo "  1. Instala Xcode desde la App Store y ábrelo una vez."
  echo "  2. Ejecuta: sudo xcode-select -s /Applications/Xcode.app/Contents/Developer"
  echo "  3. Vuelve a ejecutar ./build-app.sh"
  exit 1
fi
APP="build/Lienzo.app"

echo "▸ Compilando (${CONFIG})…"
swift build -c "${CONFIG}"
BIN="$(swift build -c "${CONFIG}" --show-bin-path)/Lienzo"

echo "▸ Armando ${APP}…"
rm -rf "${APP}"
mkdir -p "${APP}/Contents/MacOS" "${APP}/Contents/Resources"
cp "${BIN}" "${APP}/Contents/MacOS/Lienzo"
cp Support/Info.plist "${APP}/Contents/Info.plist"
cp Support/AppIcon.icns "${APP}/Contents/Resources/AppIcon.icns"

echo "▸ Firmando (ad-hoc)…"
codesign --force --deep --sign - "${APP}"

echo "✓ Listo: ${APP}"
echo "  Ábrela con:  open \"${APP}\""
echo "  O instálala: cp -R \"${APP}\" /Applications/"
