#!/usr/bin/env bash
# Prueba la configuración de firma sin usar Xcode, dispositivos ni credenciales.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/Tools"
cp Tools/instalar.sh Tools/testflight.sh "$tmp/Tools/"
cd "$tmp"
export PATH="$tmp:$PATH"
cat > git <<'STUB'
#!/usr/bin/env bash
case "$1" in
  status) ;;
  rev-list) echo 1 ;;
  rev-parse) echo prueba ;;
  *) exit 1 ;;
esac
STUB
printf '#!/bin/bash\ntouch generado\n' > xcodegen
printf '#!/bin/bash\nprintf "%%s\\n" "$@" > argumentos\nexit 42\n' > xcodebuild
chmod +x git xcodegen xcodebuild

falta() {
  if bash "Tools/$1.sh" >mensaje 2>&1; then exit 1; fi
  grep -q "$2" mensaje
  [[ ! -e generado ]]
}
compila() {
  local estado=0
  bash "Tools/$1.sh" || estado=$?
  [[ $estado == 42 ]]
  grep -Fxq "DEVELOPMENT_TEAM=$CENTAVO_TEAM" argumentos
}
unset CENTAVO_IPHONE CENTAVO_TEAM
falta instalar CENTAVO_IPHONE
grep -q CENTAVO_TEAM mensaje
falta testflight CENTAVO_TEAM
export CENTAVO_IPHONE=dispositivo
falta instalar CENTAVO_TEAM
CENTAVO_TEAM='' falta testflight CENTAVO_TEAM
export CENTAVO_TEAM=equipo
CENTAVO_IPHONE='' falta instalar CENTAVO_IPHONE
compila instalar
grep -Fxq "id=$CENTAVO_IPHONE" argumentos
unset CENTAVO_IPHONE
compila testflight
grep -Fxq 'generic/platform=iOS' argumentos
echo 'Firma verificada con herramientas simuladas.'
