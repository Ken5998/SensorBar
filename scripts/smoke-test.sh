#!/usr/bin/env bash
# Launches the built SensorBar.app against a fake PRTG server and checks that it
# starts, reads its Keychain item and polls the API. Screenshots of the panel, of
# each section of the main window and of the settings are saved to dist/smoke/.
#
# Meant for CI runners: it writes to the app's defaults and adds a Keychain item.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/dist/SensorBar.app"
OUT="$ROOT/dist/smoke"
DOMAIN="io.github.ken5998.sensorbar"
PORT=8099

mkdir -p "$OUT"
: > "$OUT/requests.log"

python3 "$ROOT/scripts/mock-prtg.py" "$PORT" "$OUT/requests.log" &
MOCK_PID=$!
# Artifacts are not always reachable for reviewers; optionally print small JPEGs into
# the log, also when the test fails.
print_screenshots() {
  [ -n "${SMOKE_SCREENSHOT_LOG:-}" ] || return 0
  for name in panel window-alarms window-devices window-log settings; do
    [ -f "$OUT/$name.png" ] || continue
    sips -s format jpeg -s formatOptions 70 -Z 1400 "$OUT/$name.png" --out "$OUT/$name.jpg" > /dev/null || continue
    echo "BEGIN-SCREENSHOT $name"
    base64 -i "$OUT/$name.jpg" | fold -w 76
    echo "END-SCREENSHOT $name"
  done
}

cleanup() {
  print_screenshots || true
  pkill -x SensorBar 2>/dev/null || true
  kill "$MOCK_PID" 2>/dev/null || true
}
trap cleanup EXIT
sleep 1

echo "==> Preparing defaults"
defaults write "$DOMAIN" notificationsEnabled -bool false
defaults write "$DOMAIN" showUnusualInMenuBar -bool true

diagnostics() {
  echo "==> Diagnostics"
  echo "--- defaults"
  defaults read "$DOMAIN" 2>&1 || true
  echo "--- keychain item"
  security find-generic-password -s "$DOMAIN" 2>&1 | head -12 || true
  echo "--- app log"
  log show --last 3m --info --debug --predicate 'subsystem == "io.github.ken5998.sensorbar"' --style compact 2>/dev/null | tail -40 || true
  echo "--- app errors"
  log show --last 3m --predicate 'process == "SensorBar" AND messageType == error' --style compact 2>/dev/null | tail -30 || true
  if pgrep -x SensorBar > /dev/null; then
    echo "--- main thread sample"
    sample SensorBar 1 2>/dev/null | head -80 || true
  fi
}

echo "==> Launching SensorBar"
# The server is added through the app's own save path (Keychain included).
open "$APP" --args --add-server "http://127.0.0.1:$PORT" --api-key smoke-token --name "Mock PRTG" --show-panel

# Wait up to 30 s for the first poll.
for _ in $(seq 1 30); do
  if grep -q '^/api/table.json' "$OUT/requests.log"; then
    break
  fi
  sleep 1
done
sleep 4

echo "==> Screenshots"
screencapture -x "$OUT/panel.png" || echo "warning: screencapture failed" >&2

if ! pgrep -x SensorBar > /dev/null; then
  echo "error: SensorBar is not running" >&2
  diagnostics
  exit 1
fi
echo "SensorBar is running"

echo "==> Requests received by the mock"
cat "$OUT/requests.log"
failed=0
grep -q '^/api/table.json?content=sensors&columns=objid' "$OUT/requests.log" || { echo "error: no table.json request" >&2; failed=1; }
grep -q 'filter_status=5' "$OUT/requests.log" || { echo "error: status filter missing" >&2; failed=1; }
grep -q 'apitoken=smoke-token' "$OUT/requests.log" || { echo "error: API key not sent" >&2; failed=1; }
grep -q '^/api/getstatus.htm?id=0' "$OUT/requests.log" || { echo "error: no getstatus request" >&2; failed=1; }
if [ "$failed" = 1 ]; then
  diagnostics
  exit 1
fi

wait_for_request() {
  for _ in $(seq 1 30); do
    if grep -q "$1" "$OUT/requests.log"; then
      return 0
    fi
    sleep 1
  done
  echo "error: no request matching $1" >&2
  return 1
}

restart_app() {
  pkill -x SensorBar 2>/dev/null || true
  for _ in $(seq 1 20); do
    pgrep -x SensorBar > /dev/null || break
    sleep 0.5
  done
  open "$APP" --args "$@"
}

require_running() {
  if ! pgrep -x SensorBar > /dev/null; then
    echo "error: SensorBar quit unexpectedly ($1)" >&2
    diagnostics
    exit 1
  fi
}

# Opening the app again shows the main window (alarms).
echo "==> Main window: alarms"
open "$APP"
sleep 4
screencapture -x "$OUT/window-alarms.png" || echo "warning: screencapture failed" >&2
require_running "main window"

echo "==> Main window: devices"
: > "$OUT/requests.log"
restart_app --show-window devices --select 2057
# The tree loads one level at a time: the probes, then the path to the selected
# device (Local Probe › Network), then that device's sensors.
wait_for_request 'content=probes.*filter_parentid=0' || failed=1
wait_for_request 'content=devices.*filter_objid=2057' || failed=1
wait_for_request 'content=groups.*&id=1&filter_parentid=1' || failed=1
wait_for_request 'content=devices.*&id=50&filter_parentid=50' || failed=1
wait_for_request 'content=sensors.*&id=2057' || failed=1
sleep 4
screencapture -x "$OUT/window-devices.png" || echo "warning: screencapture failed" >&2
require_running "device tree"
# Nothing may ask for every sensor or every device of the server.
if grep '^/api/table.json?content=sensors' "$OUT/requests.log" | grep -v -e 'filter_status=' -e '&id=' -e 'filter_objid=' -e 'filter_name='; then
  echo "error: the device tree loaded all sensors" >&2
  failed=1
fi
if grep '^/api/table.json?content=devices' "$OUT/requests.log" | grep -v -e '&id=' -e 'filter_objid=' -e 'filter_name=' -e 'filter_host='; then
  echo "error: the device tree loaded all devices" >&2
  failed=1
fi

echo "==> Main window: log"
restart_app --show-window log
wait_for_request 'content=messages' || failed=1
sleep 3
screencapture -x "$OUT/window-log.png" || echo "warning: screencapture failed" >&2
require_running "log"

echo "==> Settings"
restart_app --show-settings
sleep 4
screencapture -x "$OUT/settings.png" || echo "warning: screencapture failed" >&2
require_running "settings"

if [ "$failed" = 1 ]; then
  echo "==> Requests received by the mock"
  cat "$OUT/requests.log"
  diagnostics
  exit 1
fi
diagnostics > "$OUT/diagnostics.txt" 2>&1 || true

echo "==> Smoke test passed"
