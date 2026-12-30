#!/usr/bin/env bash
# Instala Spendiem en un iPhone conectado y desbloqueado.
# Exporta CENTAVO_IPHONE y CENTAVO_TEAM antes de ejecutar Tools/instalar.sh.
set -euo pipefail
cd "$(dirname "$0")/.."
iphone="${CENTAVO_IPHONE:-}"
team="${CENTAVO_TEAM:-}"
missing=0
if [[ -z "${iphone//[[:space:]]/}" ]]; then
  echo "Define CENTAVO_IPHONE con el UDID de tu iPhone." >&2
  missing=1
fi
if [[ -z "${team//[[:space:]]/}" ]]; then
  echo "Define CENTAVO_TEAM con el identificador de tu equipo de Apple Developer." >&2
  missing=1
fi
if (( missing )); then exit 1; fi
data="${CENTAVO_DEVICE_DERIVED_DATA:-/tmp/dd-centavo-device}"

# What «Ajustes» shows, to tell whether the iPhone has the latest: how many commits, and which
# one («+» when installed with changes not committed yet).
build="$(git rev-list --count HEAD)"
commit="$(git rev-parse --short HEAD)"
if [[ -n "$(git status --porcelain)" ]]; then commit="$commit+"; fi
xcodegen generate -q
xcodebuild -project Centavo.xcodeproj -scheme Centavo -configuration Release \
  -destination "id=$iphone" -derivedDataPath "$data" -allowProvisioningUpdates \
  DEVELOPMENT_TEAM="$team" \
  DEPLOYMENT_POSTPROCESSING=YES \
  CURRENT_PROJECT_VERSION="$build" CENTAVO_COMMIT="$commit" -jobs 4 -quiet build
app="$data/Build/Products/Release-iphoneos/Centavo.app"
echo "Peso: $(du -sh "$app" | cut -f1)"
# Without the App Group the app opens an empty store and the expenses seem gone (2026-12-10).
if ! codesign -d --entitlements - "$app" 2>/dev/null | grep -q "group.com.blandisc.centavo"; then
  echo "instalar: la firma no trae el App Group; no se instala para no esconder tus gastos." >&2
  exit 1
fi
xcrun devicectl device install app --device "$iphone" "$app"
echo "instalar: OK ($(/usr/libexec/PlistBuddy -c 'Print :CentavoCommit' "$app/Info.plist"))"
