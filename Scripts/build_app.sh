#!/bin/bash
# Compila y arma Minuta.app (sin Xcode project). Uso: ./Scripts/build_app.sh [--install]
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release
APP="build/Minuta.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Minuta "$APP/Contents/MacOS/Minuta"
cp Scripts/transcribe.py "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>local.minuta.app</string>
  <key>CFBundleName</key><string>Minuta</string>
  <key>CFBundleExecutable</key><string>Minuta</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>LSUIElement</key><true/>
  <key>NSMicrophoneUsageDescription</key><string>Minuta graba tu voz en las reuniones y la transcribe en tu equipo.</string>
  <key>NSAudioCaptureUsageDescription</key><string>Minuta graba el audio de tus reuniones virtuales.</string>
</dict></plist>
PLIST
# Firma estable si existe un certificado (para que los permisos no se reseteen en cada build); si no, ad-hoc.
IDENTITY=$(security find-identity -v -p codesigning | awk -F'"' 'NR==1{print $2}')
codesign --force --deep --sign "${IDENTITY:--}" "$APP"
echo "Listo: $APP (firma: ${IDENTITY:-ad-hoc})"
if [ "${1:-}" = "--install" ]; then
  rm -rf /Applications/Minuta.app && cp -R "$APP" /Applications/Minuta.app
  echo "Instalada en /Applications/Minuta.app"
fi
