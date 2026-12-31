#!/bin/bash
# Abre la app en el simulador de iPhone y guarda una captura de cada pantalla en salida/.
set -u
mkdir -p salida
xcodebuild -project CleoBaquiano.xcodeproj -scheme CleoBaquiano -configuration Debug -sdk iphonesimulator \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath buildsim CODE_SIGNING_ALLOWED=NO build > sim.log 2>&1 \
  || { grep -E "error:" sim.log | sort -u; exit 1; }
APP=buildsim/Build/Products/Debug-iphonesimulator/CleoBaquiano.app
ID=com.cleobaquiano.ios
UDID=$(xcrun simctl list devices available | grep -E "iPhone 1[5-9]( Pro)? \(" | head -1 | grep -oE "[0-9A-F-]{36}")
xcrun simctl boot "$UDID"; xcrun simctl bootstatus "$UDID" -b > /dev/null
xcrun simctl status_bar "$UDID" override --time "12:28" --batteryState charged --batteryLevel 87
xcrun simctl install "$UDID" "$APP"
xcrun simctl privacy "$UDID" grant location "$ID"
xcrun simctl location "$UDID" set 6.2088,-75.5680

foto() { # nombre, segundos, argumentos de la app
  local name=$1 wait=$2; shift 2
  xcrun simctl terminate "$UDID" "$ID" 2> /dev/null
  xcrun simctl launch "$UDID" "$ID" "$@" > /dev/null
  sleep "$wait"
  xcrun simctl io "$UDID" screenshot "salida/app-$name.png" > /dev/null 2>&1
  sips -Z 1300 "salida/app-$name.png" > /dev/null
}
foto inicio 12 -ssid RE_K1A2_240101
foto falta 6 -ssid ""
foto ruta 30 -ssid RE_K1A2_240101 -destino "6.2445,-75.5736,Mirador"
foto ruta-abajo 25 -ssid RE_K1A2_240101 -abajo SI -destino "6.2445,-75.5736,Mirador"
xcrun simctl location "$UDID" set 4.6533,-74.0836
foto claro 25 -ssid RE_K1A2_240101 -appTheme light -destino "4.6980,-74.0310,Usaquén"
foto buscar 8 -ssid RE_K1A2_240101 -buscar SI
foto viajes 6 -ssid RE_K1A2_240101 -vista trips
foto ajustes 12 -ssid RE_K1A2_240101 -vista settings
# La prueba de la pantalla apagada: 25 s en segundo plano y de vuelta. Lo que pasó sale del registro de la app.
xcrun simctl terminate "$UDID" "$ID" 2> /dev/null
LOG="$(xcrun simctl get_app_container "$UDID" "$ID" data)/Documents/registro.txt"
rm -f "$LOG"
xcrun simctl launch "$UDID" "$ID" -ssid RE_K1A2_240101 -vista settings -oscuro SI > /dev/null; sleep 12
xcrun simctl launch "$UDID" com.apple.Preferences > /dev/null; sleep 25
xcrun simctl launch "$UDID" "$ID" > /dev/null; sleep 6
ls -la "$LOG"
sed -n 1,60p "$LOG" | cut -c1-240 | sed "s/^/LOG /"
if grep -qE "apagada .* salieron ([0-9]+) de" "$LOG"; then
  read -r MADE WANTED < <(sed -nE 's/.*salieron ([0-9]+) de ([0-9]+) cuadros.*/\1 \2/p' "$LOG" | tail -1)
  if [ $((MADE * 100)) -ge $((WANTED * 70)) ]; then echo "BIEN  en segundo plano: $MADE de $WANTED cuadros"; else echo "FALLA en segundo plano: $MADE de $WANTED cuadros"; fi
else
  echo "FALLA la prueba en segundo plano no terminó"
fi
xcrun simctl spawn "$UDID" log show --last 3m --predicate 'process == "CleoBaquiano"' --style compact 2> /dev/null | grep -iE "fatal|crash" | head
ls -la salida
