#!/bin/bash
# Installa Spaceport in ~/Applications e lo avvia al login.
#   install-app.sh             scarica l'ultima release
#   install-app.sh <app>       usa un'app già compilata
set -euo pipefail

URL="https://github.com/sammosna/spaceport/releases/latest/download/Spaceport.zip"
DEST="$HOME/Applications/Spaceport.app"
LABEL="local.spaceport"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
LOG="$HOME/Library/Logs/Spaceport.log"
DOMAIN="gui/$(id -u)"

fingerprint() { codesign -dvvv "$1" 2>&1 | sed -n 's/^CDHash=//p'; }

APP="${1:-}"
if [[ -z "$APP" ]]; then
  TMP="$(mktemp -d)"
  trap 'rm -rf "$TMP"' EXIT
  echo "→ Scarico l'ultima versione"
  curl -fsSL "$URL" -o "$TMP/Spaceport.zip"
  ditto -x -k "$TMP/Spaceport.zip" "$TMP"
  APP="$TMP/Spaceport.app"
fi
if [[ ! -x "$APP/Contents/MacOS/Spaceport" ]]; then
  echo "App non valida: $APP" >&2
  exit 1
fi

# La firma cambia a ogni versione e i permessi vecchi non valgono più: li azzero, così macOS li richiede
RESET=""
if [[ -d "$DEST" && "$(fingerprint "$DEST")" != "$(fingerprint "$APP")" ]]; then RESET=1; fi

echo "→ Installo in $DEST"
launchctl bootout "$DOMAIN" "$PLIST" 2>/dev/null || true
mkdir -p "$HOME/Applications" "$HOME/Library/LaunchAgents" "$HOME/Library/Logs"
rm -rf "$DEST"
ditto "$APP" "$DEST"
if [[ -n "$RESET" ]]; then
  tccutil reset Accessibility "$LABEL" >/dev/null 2>&1 || true
  tccutil reset AppleEvents "$LABEL" >/dev/null 2>&1 || true
fi

cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key><string>$LABEL</string>
    <key>ProgramArguments</key>
    <array><string>$DEST/Contents/MacOS/Spaceport</string></array>
    <key>RunAtLoad</key><true/>
    <key>KeepAlive</key>
    <dict><key>SuccessfulExit</key><false/></dict>
    <key>ProcessType</key><string>Interactive</string>
    <key>StandardErrorPath</key><string>$LOG</string>
    <key>StandardOutPath</key><string>$LOG</string>
</dict>
</plist>
EOF
# Subito dopo bootout il servizio può essere ancora in chiusura
for attempt in 1 2 3 4 5; do
  if launchctl bootstrap "$DOMAIN" "$PLIST" 2>/dev/null; then break; fi
  if [[ "$attempt" == 5 ]]; then
    echo "Installato, ma non sono riuscito ad avviarlo. Apri $DEST a mano." >&2
    exit 1
  fi
  sleep 1
done

echo "✅ Spaceport è in esecuzione: cerca l'icona nella barra dei menu."
echo "   Concedi i permessi Accessibilità e Automazione quando macOS li chiede."
echo "   Log: $LOG"
