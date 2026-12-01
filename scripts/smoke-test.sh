#!/usr/bin/env bash
# Launches the built SensorBar.app against a fake PRTG server and checks that it
# starts, reads its Keychain item and polls the API. Screenshots of the panel and
# of the settings window are saved to dist/smoke/ for a visual check.
#
# Meant for CI runners: it writes to the app's defaults and to the login Keychain.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/dist/SensorBar.app"
OUT="$ROOT/dist/smoke"
DOMAIN="io.github.ken5998.sensorbar"
SERVER_ID="11111111-2222-3333-4444-555555555555"
PORT=8099

mkdir -p "$OUT"
: > "$OUT/requests.log"

python3 "$ROOT/scripts/mock-prtg.py" "$PORT" "$OUT/requests.log" &
MOCK_PID=$!
cleanup() {
  pkill -x SensorBar 2>/dev/null || true
  kill "$MOCK_PID" 2>/dev/null || true
  security delete-generic-password -s "$DOMAIN" -a "server-$SERVER_ID" > /dev/null 2>&1 || true
}
trap cleanup EXIT
sleep 1

echo "==> Configuring a server that points to the mock"
SERVERS_JSON=$(printf '[{"id":"%s","name":"Mock PRTG","url":"http://127.0.0.1:%s","authMethod":"apiToken","username":"","allowsUntrustedCertificates":false,"isEnabled":true}]' "$SERVER_ID" "$PORT")
defaults write "$DOMAIN" servers.v1 -data "$(printf '%s' "$SERVERS_JSON" | xxd -p | tr -d '\n')"
defaults write "$DOMAIN" notificationsEnabled -bool false
defaults write "$DOMAIN" showUnusualInMenuBar -bool true
security add-generic-password -U -A -s "$DOMAIN" -a "server-$SERVER_ID" -w smoke-token

echo "==> Launching SensorBar"
open "$APP" --args --show-panel
sleep 10

if ! pgrep -x SensorBar > /dev/null; then
  echo "error: SensorBar is not running" >&2
  log show --last 2m --predicate 'process == "SensorBar"' --style compact 2>/dev/null | tail -50 || true
  exit 1
fi
echo "SensorBar is running"

echo "==> Requests received by the mock"
cat "$OUT/requests.log"
grep -q '^/api/table.json?content=sensors&columns=objid' "$OUT/requests.log" || { echo "error: no table.json request" >&2; exit 1; }
grep -q 'filter_status=5' "$OUT/requests.log" || { echo "error: status filter missing" >&2; exit 1; }
grep -q 'apitoken=smoke-token' "$OUT/requests.log" || { echo "error: API key not sent (Keychain read failed?)" >&2; exit 1; }
grep -q '^/api/getstatus.htm?id=0' "$OUT/requests.log" || { echo "error: no getstatus request" >&2; exit 1; }

echo "==> Screenshots"
screencapture -x "$OUT/panel.png" || echo "warning: screencapture failed" >&2
# Opening the app again shows the settings window.
open "$APP"
sleep 3
screencapture -x "$OUT/settings.png" || echo "warning: screencapture failed" >&2

if ! pgrep -x SensorBar > /dev/null; then
  echo "error: SensorBar quit unexpectedly" >&2
  exit 1
fi
echo "==> Smoke test passed"
